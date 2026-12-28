#!/bin/sh
# [VERIFIED-GOLDEN: doanduy-12vendor-capability-lib | 2026-12-25 | DO NOT MODIFY UNLESS TARGETED]
# Capability-driven 12-Vendor Modem Library (RF telemetry, Band Mask, Cell Lock Codec, USB Mode, SIM Slot).
# Zero fabricated telemetry values: unsupported fields stay empty.
# Hex masks >32-bit are ALWAYS delegated to /usr/lib/lua/doanduy/band_mask.lua (never ash/awk/Lua double).

if [ -z "${DD_BAND_MASK_LUA:-}" ]; then
	for _dd_bm_cand in \
		/usr/lib/lua/doanduy/band_mask.lua \
		"${DOANDUY_MODEM_COMMON_LIB:+$(dirname "$DOANDUY_MODEM_COMMON_LIB")/lua/doanduy/band_mask.lua}" \
		"$(pwd)/luci-app-doanduy-modem/root/usr/lib/lua/doanduy/band_mask.lua"; do
		[ -n "$_dd_bm_cand" ] && [ -r "$_dd_bm_cand" ] && { DD_BAND_MASK_LUA="$_dd_bm_cand"; break; }
	done
	[ -n "${DD_BAND_MASK_LUA:-}" ] || DD_BAND_MASK_LUA="/usr/lib/lua/doanduy/band_mask.lua"
fi

# Source advisory hardware catalog + board/rail GPIO power recovery helpers
if ! command -v dd_catalog_model_caps >/dev/null 2>&1; then
	for _dd_cat_cand in \
		/usr/lib/doanduy_modem_catalog.sh \
		"${DOANDUY_MODEM_COMMON_LIB:+$(dirname "$DOANDUY_MODEM_COMMON_LIB")/doanduy_modem_catalog.sh}" \
		"$(pwd)/luci-app-doanduy-modem/root/usr/lib/doanduy_modem_catalog.sh"; do
		if [ -n "$_dd_cat_cand" ] && [ -r "$_dd_cat_cand" ]; then
			. "$_dd_cat_cand"
			break
		fi
	done
fi

dd_vendor_lua_bin() {
	if command -v lua5.1 >/dev/null 2>&1; then
		printf 'lua5.1\n'
	elif command -v lua >/dev/null 2>&1; then
		printf 'lua\n'
	else
		return 1
	fi
}

dd_band_csv_to_hex() {
	local csv="$1" base="${2:-1}" width="${3:-0}" _lua=""
	_lua=$(dd_vendor_lua_bin) || return 1
	[ -r "$DD_BAND_MASK_LUA" ] || return 1
	"$_lua" "$DD_BAND_MASK_LUA" --encode "$csv" "$base" "$width"
}

dd_band_hex_to_csv() {
	local hx="$1" base="${2:-1}" _lua=""
	_lua=$(dd_vendor_lua_bin) || return 1
	[ -r "$DD_BAND_MASK_LUA" ] || return 1
	"$_lua" "$DD_BAND_MASK_LUA" --decode "$hx" "$base"
}

dd_band_hex_equal() {
	local a="$1" b="$2" _lua=""
	_lua=$(dd_vendor_lua_bin) || return 1
	[ -r "$DD_BAND_MASK_LUA" ] || return 1
	"$_lua" "$DD_BAND_MASK_LUA" --equal "$a" "$b"
}

dd_band_csv_to_lohi64() {
	local csv="$1" _lua=""
	_lua=$(dd_vendor_lua_bin) || return 1
	[ -r "$DD_BAND_MASK_LUA" ] || return 1
	"$_lua" "$DD_BAND_MASK_LUA" --lohi64 "$csv"
}

dd_band_csv_to_lohi32() {
	local csv="$1" _lua=""
	_lua=$(dd_vendor_lua_bin) || return 1
	[ -r "$DD_BAND_MASK_LUA" ] || return 1
	"$_lua" "$DD_BAND_MASK_LUA" --lohi32 "$csv"
}

dd_band_lohi32_to_csv() {
	local hi="$1" lo="$2" _lua=""
	_lua=$(dd_vendor_lua_bin) || return 1
	[ -r "$DD_BAND_MASK_LUA" ] || return 1
	"$_lua" "$DD_BAND_MASK_LUA" --from-lohi32 "$hi" "$lo"
}

# Normalize vendor key across all 12 QModem vendors + Intel XMM.
dd_vendor_normalize() {
	local hint=""
	hint=$(printf '%s' "${1:-}" | tr 'A-Z' 'a-z')
	case "$hint" in
		*quectel*|*2c7c*|*1eac*|*rm5*|*rg5*|*rg200*|*ec20*|*ec21*|*ec25*|*eg25*|*ep06*|*em05*|*em12*|*em16*|*ag598*|*mh8001*|*rg650*|*rg801*) printf 'quectel\n' ;;
		*sierra*|*1199*|*18d7*|*em919*|*em929*|*em75*|*em74*|*mc73*|*mc74*) printf 'sierra\n' ;;
		*fibocom*|*2cb7*|*8087*|*0e8d:712*|*14c3:4d75*|*1508*|*1519:0452*|*fm350*|*rw350*|*fm150*|*fm160*|*fm170*|*fm190*|*fm650*|*l850*|*l860*|*l610*|*nl668*|*nl678*|*xmm7*) printf 'fibocom\n' ;;
		*huawei*|*12d1*|*12dc*|*3466*|*mt5700*|*mt5710*|*mh5000*) printf 'huawei\n' ;;
		*simcom*|*1e0e*|*1a0e*|*sim82*|*sim83*|*sim76*|*a8200*|*a7605*) printf 'simcom\n' ;;
		*foxconn*|*413c*|*0489*|*105b*|*t99w*|*t77w*|*dw58*|*dw59*) printf 'foxconn\n' ;;
		*telit*|*1bc7*|*1c5d*|*fn990*|*fn980*|*lm960*|*ln920*) printf 'telit\n' ;;
		*meig*|*2dee*|*srm8*|*slm*) printf 'meig\n' ;;
		*thales*|*1e2d*|*cinterion*|*mv31*|*mv32*) printf 'thales\n' ;;
		*gosuncn*|*305a*|*gm800*|*gm500*|*me3630*) printf 'gosuncn\n' ;;
		*neoway*|*3763*|*n510*|*nu313*) printf 'neoway\n' ;;
		*openluat*|*1782:4e00*|*air724*) printf 'openluat\n' ;;
		*) printf 'generic\n' ;;
	esac
}

# Detect Quectel 4G legacy (uses AT+QCFG="band") vs Quectel 5G (uses AT+QNWPREFCFG) vs Unisoc.
dd_quectel_subfamily() {
	local model_hint=""
	model_hint=$(printf '%s' "${1:-}" | tr 'A-Z' 'a-z')
	case "$model_hint" in
		*rm500u*|*rg200u*|*rg500u*|*ec200*|*eg915u*|*unisoc*) printf 'unisoc\n' ;;
		*rg801*|*hisilicon*) printf 'hisilicon\n' ;;
		*rm5*|*rg5*|*rg6*) printf 'qualcomm5g\n' ;;
		*ec20*|*ec21*|*ec25*|*eg25*|*ep06*|*em05*|*em12*|*em16*|*em20*) printf 'lte\n' ;;
		*) printf 'qualcomm5g\n' ;;
	esac
}

# Pure parser for secondary 9 vendors RF responses (called with an AT runner callback function).
# Outputs KV lines: V_RAT, V_LTE_PRI, V_LTE_SEC, V_NR_PRI, V_NR_SEC, V_RSRP, V_RSRQ, V_SINR, V_TEMP, V_PCI, V_ARFCN
dd_vendor_parse_rf_output() {
	local vendor="$1" raw="$2" temp_raw="${3:-}"
	local _rat="" _lte_p="" _lte_s="" _nr_p="" _nr_s="" _rsrp="" _rsrq="" _sinr="" _temp="" _pci="" _arfcn=""
	[ -n "$raw" ] || [ -n "$temp_raw" ] || return 1
	raw=$(printf '%s\n' "$raw" | tr -d '\r')
	temp_raw=$(printf '%s\n' "$temp_raw" | tr -d '\r')
	case "$vendor" in
		huawei)
			# ^HCSQ: "NR",<rsrp_idx>,<rsrq_idx>,<sinr_idx>  or "LTE",<rssi>,<rsrp>,<sinr>,<rsrq>
			IFS='|' read -r _rat _rsrp _rsrq _sinr <<EOF_HW
$(printf '%s\n' "$raw" | awk -F'[:,]' '
				/\^HCSQ:/ {
					r=$2; gsub(/[ "]/, "", r)
					if (r == "NR") {
						p=$3+0; s=$4+0; q=$5+0
						print "5G NR|" ((p>=0 && p<=126) ? (p-156) : "") "|" ((q>=0 && q<=126) ? int((q/2)-43) : "") "|" ((s>=0 && s<=127) ? int((s/2)-23) : "")
						exit
					} else if (r == "LTE") {
						p=$4+0; s=$5+0; q=$6+0
						print "4G LTE|" ((p>=0 && p<=97) ? (p-140) : "") "|" ((q>=0 && q<=34) ? int((q/2)-20) : "") "|" ((s>=0 && s<=251) ? int((s*0.2)-20) : "")
						exit
					}
				}
			')
EOF_HW
			_temp=$(printf '%s\n' "$temp_raw" | awk -F'[:,]' '/\^CHIPTEMP:/{m=0; for(i=2;i<=NF;i++){v=$i+0; if(v>=100) v=int(v/10); if(v>=10 && v<=120 && v>m) m=v} if(m>0) print m; exit}')
			_lte_p=$(printf '%s\n' "$raw" | awk -F'[:,]' '/\^HFREQINFO:/{if(($3+0)==6){b=$4+0; if(b>0){print "B" b; exit}}}')
			_lte_s=$(printf '%s\n' "$raw" | awk -F'[:,]' '/\^HFREQINFO:/{if(($3+0)==6){c++; b=$4+0; if(c>1 && b>0){s=(s==""?"B" b:s " + B" b)}}} END{if(s!="") print s}')
			_nr_p=$(printf '%s\n' "$raw" | awk -F'[:,]' '/\^HFREQINFO:/{if(($3+0)==7){b=$4+0; if(b>0){print "n" b; exit}}}')
			_nr_s=$(printf '%s\n' "$raw" | awk -F'[:,]' '/\^HFREQINFO:/{if(($3+0)==7){c++; b=$4+0; if(c>1 && b>0){s=(s==""?"n" b:s " + n" b)}}} END{if(s!="") print s}')
			;;
		simcom)
			# +CPSI: LTE,Online,...,EUTRAN-BAND3,1650,...,rsrq,rsrp,rssi,snr
			# +CPSI: NR5G_SA / NR5G_NSA,Online,...,NR5G_BAND78,633984,rsrp,rsrq,sinr (NSA returns both LTE & NR5G_NSA lines!)
			IFS='|' read -r _rat _lte_p _nr_p _pci _arfcn _rsrp _rsrq _sinr <<EOF_SC
$(printf '%s\n' "$raw" | awk -F'[:,]' '
				/\+CPSI:/ {
					sys=$2; gsub(/[ "]/, "", sys)
					if (sys ~ /NR5G/) {
						b=""; a=""; pc=""; rp=""; rq=""; sn=""
						for(i=2;i<=NF;i++){
							g=$i; gsub(/[ "]/,"",g)
							if(g ~ /^NR5G_BAND[0-9]+$/){sub(/^NR5G_BAND/,"n",g); b=g}
							else if(g ~ /^[0-9]+$/ && a=="" && b!="") a=g
						}
						if(NF>=10){
							pc=$6; gsub(/[^0-9]/,"",pc)
							rp=int($8/10); rq=int($9/10); sn=int($10/10)
						}
						if(rp>-30 || rp<-160) rp=""
						if(b!="") nr_b=b
						if(rp!="") { nr_rp=rp; nr_rq=rq; nr_sn=sn }
						if(pc!="") nr_pc=pc
						if(a!="") nr_a=a
						saw_nr = (sys ~ /NSA/) ? "nsa" : "sa"
					} else if (sys == "LTE") {
						b=""; a=""; pc=""
						for(i=2;i<=NF;i++){
							g=$i; gsub(/[ "]/,"",g)
							if(g ~ /^EUTRAN-BAND[0-9]+$/){sub(/^EUTRAN-BAND/,"B",g); b=g; if(i+1<=NF){ a=$(i+1); gsub(/[^0-9]/,"",a) }}
						}
						pc=$6; gsub(/[^0-9]/,"",pc)
						rp=""; rq=""; sn=""
						if(NF>=14){ rq=int($11/10); rp=int($12/10); sn=int($14/10) }
						if(rp>-30 || rp<-160) rp=""
						if(b!="") lte_b=b
						if(rp!="") { lte_rp=rp; lte_rq=rq; lte_sn=sn }
						if(pc!="") lte_pc=pc
						if(a!="") lte_a=a
						saw_lte = 1
					}
				}
				END {
					rat=""
					if (saw_lte && saw_nr != "") rat="5G NSA"
					else if (saw_nr == "nsa") rat="5G NSA"
					else if (saw_nr == "sa") rat="5G SA"
					else if (saw_lte) rat="4G LTE"
					rp = (nr_rp != "") ? nr_rp : lte_rp
					rq = (nr_rq != "") ? nr_rq : lte_rq
					sn = (nr_sn != "") ? nr_sn : lte_sn
					pc = (lte_pc != "") ? lte_pc : nr_pc
					ar = (lte_a != "") ? lte_a : nr_a
					if (rat != "" || lte_b != "" || nr_b != "")
						printf "%s|%s|%s|%s|%s|%s|%s|%s\n", rat, lte_b, nr_b, pc, ar, rp, rq, sn
				}
			')
EOF_SC
			_temp=$(printf '%s\n' "$temp_raw" | sed -nE 's/.*\+CPMUTEMP:[[:space:]]*([0-9]+).*/\1/p' | head -n 1)
			;;
		foxconn)
			# Foxconn / Dell T99W175 / T99W373 / T99W640 / DW5930e (AT^DEBUG? + AT^TEMP?)
			IFS='|' read -r _rat _lte_p _lte_s _nr_p _nr_s _pci _arfcn _rsrp _rsrq _sinr <<EOF_FX
$(printf '%s\n' "$raw" | awk '
				/RAT:/ { r=$0; sub(/.*RAT:[[:space:]]*/, "", r); sub(/[[:space:]].*/, "", r); rat=r }
				/LTE[[:space:]]+band:/ || /LTE_BAND:/ {
					line=$0; sub(/.*band:[[:space:]]*/, "", line); sub(/.*LTE_BAND:[[:space:]]*/, "", line)
					sub(/[[:space:],].*/, "", line); gsub(/[^0-9B]/, "", line); sub(/^B/, "", line)
					if (line ~ /^[1-9][0-9]*$/) lte_p = "B" line
				}
				/SCC[0-9]*[[:space:]]+.*LTE.*band:/ || /LTE[[:space:]]+SCC[0-9]*.*band:/ {
					if (tolower($0) ~ /inactive|deactive/) next
					line=$0; sub(/.*band:[[:space:]]*/, "", line); sub(/[[:space:],].*/, "", line); gsub(/[^0-9B]/, "", line); sub(/^B/, "", line)
					if (line ~ /^[1-9][0-9]*$/) lte_s = (lte_s == "" ? "B" line : lte_s " + B" line)
				}
				/NR5?G?[[:space:]]+band:/ || /NR_BAND:/ {
					line=$0; sub(/.*band:[[:space:]]*/, "", line); sub(/.*NR_BAND:[[:space:]]*/, "", line)
					sub(/[[:space:],].*/, "", line); gsub(/[^0-9nN]/, "", line); sub(/^[nN]/, "", line)
					if (line ~ /^[1-9][0-9]*$/) {
						if (nr_p == "") nr_p = "n" line
						else nr_s = (nr_s == "" ? "n" line : nr_s " + n" line)
					}
				}
				/PCI:/ { if (match($0, /PCI:[[:space:]]*[0-9]+/)) { v=substr($0,RSTART,RLENGTH); sub(/.*:/,"",v); gsub(/[[:space:]]/,"",v); if(pci=="") pci=v } }
				/(EARFCN|Rx chan|DL_CHAN|NR_ARFCN):/ { if (match($0, /(EARFCN|Rx chan|DL_CHAN|NR_ARFCN):[[:space:]]*[0-9]+/)) { v=substr($0,RSTART,RLENGTH); sub(/.*:/,"",v); gsub(/[[:space:]]/,"",v); if(arfcn=="") arfcn=v } }
				/RSRP/ { if (match($0, /RSRP[^0-9-]*-[0-9]+/)) { v=substr($0,RSTART,RLENGTH); sub(/^[^-]*/,"",v); if(rsrp=="") rsrp=v } }
				/RSRQ/ { if (match($0, /RSRQ[^0-9-]*-[0-9]+/)) { v=substr($0,RSTART,RLENGTH); sub(/^[^-]*/,"",v); if(rsrq=="") rsrq=v } }
				/SINR/ { if (match($0, /SINR[^0-9-]*-?[0-9]+/)) { v=substr($0,RSTART,RLENGTH); sub(/^[^0-9-]*/,"",v); if(sinr=="") sinr=v } }
				END {
					if (rat == "") {
						if (lte_p != "" && nr_p != "") rat = "5G NSA"
						else if (nr_p != "") rat = "5G SA"
						else if (lte_p != "") rat = "4G LTE"
					}
					printf "%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n", rat, lte_p, lte_s, nr_p, nr_s, pci, arfcn, rsrp, rsrq, sinr
				}
			')
EOF_FX
			_temp=$(printf '%s\n' "$temp_raw" | awk '
				tolower($0) ~ /temp|therm|tsens|pa_therm|modem_skin|[0-9]+[[:space:]]*c/ {
					line=$0
					while (match(line, /[0-9]+/)) {
						v = substr(line, RSTART, RLENGTH) + 0
						if (v >= 1000 && v <= 120000) v = int(v / 1000)
						else if (v >= 150 && v <= 1200) v = int(v / 10)
						if (v >= 15 && v <= 115 && v > m) m = v
						line = substr(line, RSTART + RLENGTH)
					}
				}
				END { if (m > 0) print m }
			')
			;;
		telit)
			# Telit FN990/FN980/LM960 (#RFSTS: LTE/5G NR + #TEMPMON)
			IFS='|' read -r _rat _lte_p _nr_p _pci _arfcn _rsrp _rsrq _sinr <<EOF_TL
$(printf '%s\n' "$raw" | awk -F'[:,]' '
				/#RFSTS:/ {
					for(i=2;i<=NF;i++){
						g=$i; gsub(/[ "]/,"",g)
						if(g~/^B[1-9][0-9]*$/ && lte_p=="") lte_p=g
						else if(g~/^[nN][1-9][0-9]*$/ && nr_p=="") { sub(/^N/,"n",g); nr_p=g }
					}
					if(NF>=5){
						a=$3; gsub(/[^0-9]/,"",a); if(arfcn=="" && a!="") arfcn=a
						rp=$4; gsub(/[^0-9-]/,"",rp); if(rp~/^-[0-9]+$/ && (rp+0)>=-155 && (rp+0)<=-40 && rsrp=="") rsrp=rp
						rq=$5; gsub(/[^0-9-]/,"",rq); if(rq~/^-[0-9]+$/ && (rq+0)>=-43 && (rq+0)<=0 && rsrq=="") rsrq=rq
					}
					if(NF>=11){
						pc=$11; gsub(/[^0-9]/,"",pc); if(pci=="" && pc~/^[0-9]+$/ && (pc+0)<=1007) pci=pc
					}
				}
				END {
					rat = (lte_p!="" && nr_p!="") ? "5G NSA" : ((nr_p!="") ? "5G SA" : ((lte_p!="") ? "4G LTE" : ""))
					printf "%s|%s|%s|%s|%s|%s|%s|%s\n", rat, lte_p, nr_p, pci, arfcn, rsrp, rsrq, sinr
				}
			')
EOF_TL
			_temp=$(printf '%s\n' "$temp_raw" | sed -nE 's/.*#TEMPMON:[[:space:]]*[0-9]+,([0-9]+).*/\1/p' | head -n 1)
			;;
		meig)
			# MeiG SRM815/821/825/825N (+SGCELLINFOEX: / +SGCELLINFO:)
			IFS='|' read -r _rat _lte_p _nr_p _pci _arfcn _rsrp _rsrq _sinr <<EOF_MG
$(printf '%s\n' "$raw" | awk -F'[:,]' '
				/\+SGCELLINFO/ {
					if ($0 ~ /NR5G|5G/) {
						for(i=2;i<=NF;i++){
							g=$i; gsub(/[ "]/,"",g)
							if(g~/^(NR5G_BAND|n|N)[1-9][0-9]*$/ && nr_p==""){ sub(/^(NR5G_BAND|N)/,"n",g); nr_p=g }
						}
					} else if ($0 ~ /LTE/) {
						for(i=2;i<=NF;i++){
							g=$i; gsub(/[ "]/,"",g)
							if(g~/^(LTE_BAND|B)[1-9][0-9]*$/ && lte_p==""){ sub(/^LTE_BAND/,"B",g); lte_p=g }
						}
					}
					if (match($0, /PCI[^0-9]*[0-9]+/)) { v=substr($0,RSTART,RLENGTH); gsub(/[^0-9]/,"",v); if(pci=="") pci=v }
					if (match($0, /(ARFCN|EARFCN)[^0-9]*[0-9]+/)) { v=substr($0,RSTART,RLENGTH); gsub(/[^0-9]/,"",v); if(arfcn=="") arfcn=v }
					if (match($0, /RSRP[^0-9-]*-[0-9]+/)) { v=substr($0,RSTART,RLENGTH); sub(/^[^-]*/,"",v); if(rsrp=="") rsrp=v }
					if (match($0, /RSRQ[^0-9-]*-[0-9]+/)) { v=substr($0,RSTART,RLENGTH); sub(/^[^-]*/,"",v); if(rsrq=="") rsrq=v }
					if (match($0, /SINR[^0-9-]*-?[0-9]+/)) { v=substr($0,RSTART,RLENGTH); sub(/^[^0-9-]*/,"",v); if(sinr=="") sinr=v }
				}
				END {
					rat = (lte_p!="" && nr_p!="") ? "5G NSA" : ((nr_p!="") ? "5G SA" : ((lte_p!="") ? "4G LTE" : ""))
					printf "%s|%s|%s|%s|%s|%s|%s|%s\n", rat, lte_p, nr_p, pci, arfcn, rsrp, rsrq, sinr
				}
			')
EOF_MG
			_temp=$(printf '%s\n' "$temp_raw" | sed -nE 's/.*\+TEMP:[^0-9]*([0-9]+).*/\1/p' | head -n 1)
			;;
		thales)
			# ^SMONI: 4G,EARFCN,Band,DL_BW,UL_BW,Mode,MCC,MNC,TAC,GlobalID,PCI,RSRP,RSRQ,...
			IFS='|' read -r _rat _arfcn _lte_p _pci _rsrp _rsrq <<EOF_TH
$(printf '%s\n' "$raw" | awk -F'[:,]' '
				/\^SMONI:[[:space:]]*4G/ {
					a=$3; b=$4; pc=$12; rp=$13; rq=$14
					gsub(/[ "]/,"",a); gsub(/[ "]/,"",b); gsub(/[ "]/,"",pc); gsub(/[ "]/,"",rp); gsub(/[ "]/,"",rq)
					print "4G LTE|" a "|" (b+0>0 ? "B" b : "") "|" pc "|" rp "|" rq
					exit
				}
			')
EOF_TH
			_temp=$(printf '%s\n' "$temp_raw" | sed -nE 's/.*\^SCTM:[^,]*,[^,]*,([0-9]+).*/\1/p' | head -n 1)
			;;
		gosuncn)
			_rat=$(printf '%s\n' "$raw" | awk '/\+ZCELLINFO:/{if($0~/NR/) print "5G NR"; else if($0~/LTE/) print "4G LTE"; exit}')
			_rsrp=$(printf '%s\n' "$raw" | sed -nE 's/.*RSRP[^0-9-]*(-[0-9]+).*/\1/p' | head -n 1)
			_rsrq=$(printf '%s\n' "$raw" | sed -nE 's/.*RSRQ[^0-9-]*(-[0-9]+).*/\1/p' | head -n 1)
			_sinr=$(printf '%s\n' "$raw" | sed -nE 's/.*SINR[^0-9-]*(-?[0-9]+).*/\1/p' | head -n 1)
			_temp=$(printf '%s\n' "$temp_raw" | sed -nE 's/.*\+ZTEMP:[^0-9]*([0-9]+).*/\1/p' | head -n 1)
			;;
		neoway|openluat)
			# Parse +CESQ: <rxlev>,<ber>,<rscp>,<ecno>,<rsrq>,<rsrp>[,<ss_rsrq>,<ss_rsrp>,<ss_sinr>]
			IFS='|' read -r _rsrq _rsrp _sinr <<EOF_CESQ
$(printf '%s\n' "$raw" | awk -F'[:,]' '
				/\+CESQ:/ {
					q5=($6!="" ? $6+0 : 255); p6=($7!="" ? $7+0 : 255)
					q7=($8!="" ? $8+0 : 255); p8=($9!="" ? $9+0 : 255); s9=($10!="" ? $10+0 : 255)
					rp=""; rq=""; sn=""
					if(p8<=126 && p8!=255) rp=p8-156; else if(p6<=97 && p6!=255) rp=p6-140
					if(q7<=126 && q7!=255) rq=int(q7/2)-43; else if(q5<=34 && q5!=255) rq=int(q5/2)-20
					if(s9<=127 && s9!=255) sn=int(s9/2)-23
					print rq "|" rp "|" sn
					exit
				}
			')
EOF_CESQ
			[ -n "$_rsrp" ] && _rat="4G LTE"
			;;
	esac
	printf "V_RAT='%s'\nV_LTE_PRI='%s'\nV_LTE_SEC='%s'\nV_NR_PRI='%s'\nV_NR_SEC='%s'\nV_RSRP='%s'\nV_RSRQ='%s'\nV_SINR='%s'\nV_TEMP='%s'\nV_PCI='%s'\nV_ARFCN='%s'\n" \
		"$_rat" "$_lte_p" "$_lte_s" "$_nr_p" "$_nr_s" "$_rsrp" "$_rsrq" "$_sinr" "$_temp" "$_pci" "$_arfcn"
}

# Parse active Carrier Aggregation (PCC + SCCs) with exact MHz bandwidth for Quectel/Fibocom/Sierra/Huawei/Foxconn/SIMCom/Telit/MeiG.
# Outputs pipe-delimited lines: role|rat|band|bw_mhz|arfcn|pci|rsrp|rsrq|sinr
dd_parse_ca_carriers() {
	local vendor="$1" raw="${2:-}"
	[ -n "$raw" ] || return 0
	printf '%s\n' "$raw" | tr -d '\r' | awk -v vendor="$vendor" '
		function lte_rb_mhz(v) {
			v += 0
			if (v == 6) return "1.4"
			if (v == 15) return "3"
			if (v == 25) return "5"
			if (v == 50) return "10"
			if (v == 75) return "15"
			if (v == 100) return "20"
			if (v == 5 || v == 10 || v == 20) return v ""
			return ""
		}
		function nr_bw_mhz(v) {
			v += 0
			if (v == 0) return "5"
			if (v == 1) return "10"
			if (v == 2) return "15"
			if (v == 3) return "20"
			if (v == 4) return "25"
			if (v == 5) return "30"
			if (v == 6) return "40"
			if (v == 7) return "50"
			if (v == 8) return "60"
			if (v == 9) return "70"
			if (v == 10) return "80"
			if (v == 11) return "90"
			if (v == 12) return "100"
			if (v == 13) return "200"
			if (v == 14) return "400"
			if (v == 20 || v == 25 || v == 30 || v == 40 || v == 50 || v == 60 || v == 70 || v == 80 || v == 90 || v == 100 || v == 200 || v == 400) return v ""
			return ""
		}
		function fib_nr_bw_mhz(v) {
			# Only accept unambiguous standard MHz values; keep unverified Fibocom NR enum/RB codes unknown (bw_complete=0)
			v += 0
			if (v == 5 || v == 10 || v == 15 || v == 20 || v == 25 || v == 30 || v == 40 || v == 50 || v == 60 || v == 70 || v == 80 || v == 90 || v == 100 || v == 200 || v == 400) return v ""
			return ""
		}
		function khz_to_mhz(k, m) {
			gsub(/[^0-9]/, "", k)
			if (k == "" || (k + 0) <= 0) return ""
			m = (k + 0) / 1000
			if (m == int(m)) return sprintf("%d", m)
			return sprintf("%.1f", m)
		}
		function fib_band(code, b) {
			gsub(/[^0-9]/, "", code)
			if (code == "") return ""
			b = code + 0
			if (b > 100 && b < 500) return "B" (b - 100)
			if (b >= 50000 && b < 51000) { b -= 50000; if (b >= 1 && b <= 512) return "n" b }
			if (b >= 5000 && b < 6000) { b -= 5000; if (b >= 1 && b <= 512) return "n" b }
			if (b >= 500 && b < 1000) { b -= 500; if (b >= 1 && b <= 512) return "n" b }
			return ""
		}
		function clean_rf(v) {
			gsub(/[[:space:]"]/, "", v)
			if (v !~ /^-?[0-9]+(\.[0-9]+)?$/) return ""
			if (v == "-32768" || v == "32767" || v == "255" || v == "-255") return ""
			return v
		}
		vendor == "quectel" && /^[[:space:]]*\+QCAINFO:/ {
			n = split($0, row, ",")
			for (i = 1; i <= n; i++) gsub(/[[:space:]"]/, "", row[i])
			role = ""
			if (row[1] ~ /:PCC$/) role = "PCC"
			else if (row[1] ~ /:SCC$/) role = "SCC"
			if (role == "") next
			if (row[4] !~ /^(LTE|NR5G)BAND[1-9][0-9]*$/) next
			if (role == "SCC" && row[4] ~ /^LTEBAND/ && row[5] != "2") next
			if (role == "SCC" && row[4] ~ /^NR5GBAND/ && row[5] != "2" && row[5] != "1") next
			band = row[4]
			rat = (band ~ /^NR5GBAND/) ? "5G NR" : "4G LTE"
			sub(/^LTEBAND/, "B", band)
			sub(/^NR5GBAND/, "n", band)
			arfcn = (row[2] ~ /^[0-9]+$/) ? row[2] : ""
			bw = (rat == "5G NR") ? nr_bw_mhz(row[3]) : lte_rb_mhz(row[3])
			pci = (n >= 6 && row[6] ~ /^[0-9]+$/) ? row[6] : ""
			rsrp = (n >= 7) ? clean_rf(row[7]) : ""
			rsrq = (n >= 8) ? clean_rf(row[8]) : ""
			sinr = (n >= 10) ? clean_rf(row[10]) : ((n >= 9 && rat == "5G NR") ? clean_rf(row[9]) : "")
			printf "%s|%s|%s|%s|%s|%s|%s|%s|%s\n", role, rat, band, bw, arfcn, pci, rsrp, rsrq, sinr
		}
		vendor == "fibocom" {
			line = $0
			sub(/^[[:space:]]*(\+GTCAINFO:[[:space:]]*)?/, "", line)
			if (line ~ /^(PCC|SCC[[:space:]]*[0-9]+)[[:space:]]*:/) {
				role = line; sub(/:.*/, "", role); gsub(/[[:space:]]+/, "", role)
				sub(/^[^:]*:/, "", line); gsub(/[[:space:]]/, "", line)
				n = split(line, row, ",")
				if (role == "PCC") {
					band = fib_band(row[1])
					if (band == "") next
					rat = (band ~ /^n/) ? "5G NR" : "4G LTE"
					pci = (n >= 2 && row[2] ~ /^[0-9]+$/) ? row[2] : ""
					arfcn = (n >= 3 && row[3] ~ /^[0-9]+$/) ? row[3] : ""
					bw = (n >= 4 && row[4] ~ /^[0-9]+$/) ? ((rat == "5G NR") ? fib_nr_bw_mhz(row[4]) : lte_rb_mhz(row[4])) : ""
					printf "PCC|%s|%s|%s|%s|%s|||\n", rat, band, bw, arfcn, pci
				} else if (row[1] == "2") {
					band = fib_band(row[3])
					if (band == "") next
					rat = (band ~ /^n/) ? "5G NR" : "4G LTE"
					pci = (n >= 4 && row[4] ~ /^[0-9]+$/) ? row[4] : ""
					arfcn = (n >= 5 && row[5] ~ /^[0-9]+$/) ? row[5] : ""
					bw = (n >= 6 && row[6] ~ /^[0-9]+$/) ? ((rat == "5G NR") ? fib_nr_bw_mhz(row[6]) : lte_rb_mhz(row[6])) : ""
					printf "%s|%s|%s|%s|%s|%s|||\n", role, rat, band, bw, arfcn, pci
				}
			}
		}
		vendor == "sierra" {
			if (match($0, /LTE band:[[:space:]]*B[0-9]+/)) {
				b = substr($0, RSTART, RLENGTH); sub(/.*:/, "", b); gsub(/[[:space:]]/, "", b)
				s_lte_b = b
			}
			if (match($0, /LTE bw:[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*MHz/)) {
				w = substr($0, RSTART, RLENGTH); sub(/.*:/, "", w); sub(/MHz.*/, "", w); gsub(/[[:space:]]/, "", w)
				s_lte_bw = w
			}
			if (match($0, /LTE Rx chan:[[:space:]]*[0-9]+/)) {
				c = substr($0, RSTART, RLENGTH); sub(/.*:/, "", c); gsub(/[[:space:]]/, "", c)
				s_lte_ch = c
			}
			if (match($0, /LTE S(CC|SC)[0-9]+ state:[[:space:]]*ACTIVE/)) {
				scc_n = substr($0, RSTART, RLENGTH); gsub(/[^0-9]/, "", scc_n)
				sb = ""; sw = ""
				if (match($0, /band:[[:space:]]*B[0-9]+/)) { sb = substr($0, RSTART, RLENGTH); sub(/.*:/, "", sb); gsub(/[[:space:]]/, "", sb) }
				if (match($0, /bw:[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*MHz/)) { sw = substr($0, RSTART, RLENGTH); sub(/.*:/, "", sw); sub(/MHz.*/, "", sw); gsub(/[[:space:]]/, "", sw) }
				if (sb != "") { s_scc_cnt++; s_scc_b[s_scc_cnt] = sb; s_scc_bw[s_scc_cnt] = sw; s_scc_id[s_scc_cnt] = (scc_n != "" ? "SCC" scc_n : "SCC") }
			}
			if ($0 ~ /System mode:[[:space:]]*(ENDC|NR5G)/) s_sys_nr = 1
			if (tolower($0) ~ /nr5g band:[[:space:]]*no band/) s_nr_noband = 1
			if ($0 ~ /NR5G RSRP[^:]*:[[:space:]]*-[0-9]+/) s_nr_rsrp = 1
			if (match($0, /NR5G band:[[:space:]]*[nN]?[1-9][0-9]*/)) {
				nb = substr($0, RSTART, RLENGTH); sub(/.*:/, "", nb); gsub(/[[:space:]]/, "", nb); sub(/^[nN]/, "n", nb)
				if (nb ~ /^[0-9]+$/) nb = "n" nb
				s_nr_b = nb
				s_nr_noband = 0
			}
			if (match($0, /NR5G bw:[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*MHz/)) {
				nw = substr($0, RSTART, RLENGTH); sub(/.*:/, "", nw); sub(/MHz.*/, "", nw); gsub(/[[:space:]]/, "", nw)
				s_nr_bw = nw
			}
			if (match($0, /NR5G Rx chan:[[:space:]]*[0-9]+/)) {
				nc = substr($0, RSTART, RLENGTH); sub(/.*:/, "", nc); gsub(/[[:space:]]/, "", nc)
				s_nr_ch = nc
			}
		}
		vendor == "huawei" && /\^HFREQINFO:/ {
			line = $0; sub(/^.*\^HFREQINFO:[[:space:]]*/, "", line); gsub(/[[:space:]]/, "", line)
			n = split(line, row, ",")
			if (n >= 6 && (row[2] == "6" || row[2] == "7") && (row[3] + 0) > 0) {
				hw_n++
				rat = (row[2] == "7") ? "5G NR" : "4G LTE"
				band = (row[2] == "7") ? ("n" (row[3] + 0)) : ("B" (row[3] + 0))
				role = (hw_n == 1) ? "PCC" : ("SCC" (hw_n - 1))
				arfcn = (row[4] ~ /^[0-9]+$/) ? row[4] : ""
				bw = khz_to_mhz(row[6])
				printf "%s|%s|%s|%s|%s||||\n", role, rat, band, bw, arfcn
			}
		}
		vendor == "foxconn" {
			if (match($0, /LTE[[:space:]]+band:[[:space:]]*B?[1-9][0-9]*/)) {
				b = substr($0, RSTART, RLENGTH); sub(/.*:/, "", b); gsub(/[[:space:]B]/, "", b)
				fx_lte_b = "B" b
			}
			if (match($0, /LTE[[:space:]]+bw:[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*MHz/)) {
				w = substr($0, RSTART, RLENGTH); sub(/.*:/, "", w); sub(/MHz.*/, "", w); gsub(/[[:space:]]/, "", w)
				fx_lte_bw = w
			}
			if (match($0, /(LTE[[:space:]]+SCC|SCC[0-9]+.*LTE).*band:[[:space:]]*B?[1-9][0-9]*/) && tolower($0) !~ /inactive|deactive/) {
				sb = substr($0, RSTART, RLENGTH); sub(/.*band:[[:space:]]*/, "", sb); gsub(/[[:space:]B]/, "", sb)
				sw = ""
				if (match($0, /bw:[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*MHz/)) { sw = substr($0, RSTART, RLENGTH); sub(/.*:/, "", sw); sub(/MHz.*/, "", sw); gsub(/[[:space:]]/, "", sw) }
				if (sb ~ /^[1-9][0-9]*$/) { fx_scc_cnt++; fx_scc_b[fx_scc_cnt] = "B" sb; fx_scc_bw[fx_scc_cnt] = sw }
			}
			if (match($0, /NR5?G?[[:space:]]+band:[[:space:]]*[nN]?[1-9][0-9]*/)) {
				nb = substr($0, RSTART, RLENGTH); sub(/.*:/, "", nb); gsub(/[[:space:]nN]/, "", nb)
				fx_nr_b = "n" nb
			}
			if (match($0, /NR5?G?[[:space:]]+bw:[[:space:]]*[0-9]+(\.[0-9]+)?[[:space:]]*MHz/)) {
				nw = substr($0, RSTART, RLENGTH); sub(/.*:/, "", nw); sub(/MHz.*/, "", nw); gsub(/[[:space:]]/, "", nw)
				fx_nr_bw = nw
			}
		}
		vendor == "simcom" && /\+C(CAINFO|PSI):/ {
			line = $0; sub(/^.*\+C(CAINFO|PSI):[[:space:]]*/, "", line)
			n = split(line, row, ",")
			for (i = 1; i <= n; i++) gsub(/[[:space:]"]/, "", row[i])
			band = ""; rat = ""; bw = ""; arfcn = ""; pci = ""; rsrp = ""; sinr = ""
			for (i = 1; i <= n; i++) {
				if (row[i] ~ /^EUTRAN-BAND[1-9][0-9]*$/) { band = row[i]; sub(/^EUTRAN-BAND/, "B", band); rat = "4G LTE"; if (i+1<=n && row[i+1]~/^[0-9]+$/) arfcn = row[i+1] }
				else if (row[i] ~ /^NR5G_BAND[1-9][0-9]*$/) { band = row[i]; sub(/^NR5G_BAND/, "n", band); rat = "5G NR"; if (i+1<=n && row[i+1]~/^[0-9]+$/) arfcn = row[i+1] }
			}
			if (band != "") {
				sc_n++
				role = (row[1] ~ /^SCC/ || sc_n > 1) ? ("SCC" (sc_n > 1 ? sc_n - 1 : 1)) : "PCC"
				if ($0 ~ /\+CPSI:/ && rat == "4G LTE" && n >= 10) {
					if (row[9] ~ /^[0-9]+$/) bw = lte_rb_mhz(row[9])
					if (bw == "" && row[9] ~ /^[0-5]$/) {
						if (row[9]=="0") bw="1.4"; else if (row[9]=="1") bw="3"; else if (row[9]=="2") bw="5"; else if (row[9]=="3") bw="10"; else if (row[9]=="4") bw="15"; else if (row[9]=="5") bw="20"
					}
					if (row[5] ~ /^[0-9]+$/) pci = row[5]
				} else if ($0 ~ /\+CCAINFO:/ && n >= 6) {
					if (row[4] ~ /^[0-9]+$/) bw = (rat == "5G NR") ? nr_bw_mhz(row[4]) : lte_rb_mhz(row[4])
					if (row[5] ~ /^[0-9]+$/) pci = row[5]
				}
				printf "%s|%s|%s|%s|%s|%s|||\n", role, rat, band, bw, arfcn, pci
			}
		}
		vendor == "telit" && /#CAINFOEXT:/ {
			line = $0; sub(/^.*#CAINFOEXT:[[:space:]]*/, "", line)
			n = split(line, row, ",")
			for (i = 1; i <= n; i++) gsub(/[[:space:]"]/, "", row[i])
			band = ""; rat = ""; bw = ""; arfcn = ""; pci = ""; rsrp = ""; sinr = ""
			for (i = 1; i <= n; i++) {
				if (row[i] ~ /^B[1-9][0-9]*$/ && band == "") { band = row[i]; rat = "4G LTE" }
				else if (row[i] ~ /^[nN][1-9][0-9]*$/ && band == "") { band = row[i]; sub(/^N/, "n", band); rat = "5G NR" }
				else if (row[i] ~ /^[0-9]+(\.[0-9]+)?MHz$/ && bw == "") { bw = row[i]; sub(/MHz$/, "", bw) }
			}
			if (band != "") {
				tl_n++
				role = (row[1] ~ /^SCC/ || tl_n > 1) ? ("SCC" (tl_n > 1 ? tl_n - 1 : 1)) : "PCC"
				printf "%s|%s|%s|%s|%s|%s|||\n", role, rat, band, bw, arfcn, pci
			}
		}
		vendor == "meig" && /\+SGCELLINFOEX:/ {
			line = $0; sub(/^.*\+SGCELLINFOEX:[[:space:]]*/, "", line)
			n = split(line, row, ",")
			for (i = 1; i <= n; i++) gsub(/[[:space:]"]/, "", row[i])
			band = ""; rat = ""; bw = ""; arfcn = ""; pci = ""
			for (i = 1; i <= n; i++) {
				if (row[i] ~ /^(LTE_BAND|B)[1-9][0-9]*$/ && band == "") { band = row[i]; sub(/^LTE_BAND/, "B", band); rat = "4G LTE" }
				else if (row[i] ~ /^(NR5G_BAND|n|N)[1-9][0-9]*$/ && band == "") { band = row[i]; sub(/^(NR5G_BAND|N)/, "n", band); rat = "5G NR" }
				else if (row[i] ~ /^[0-9]+(\.[0-9]+)?MHz$/ && bw == "") { bw = row[i]; sub(/MHz$/, "", bw) }
			}
			if (band != "") {
				mg_n++
				role = (row[1] ~ /^SCC/ || mg_n > 1) ? ("SCC" (mg_n > 1 ? mg_n - 1 : 1)) : "PCC"
				printf "%s|%s|%s|%s|%s|%s|||\n", role, rat, band, bw, arfcn, pci
			}
		}
		END {
			if (vendor == "sierra") {
				if (s_nr_b == "" && s_sys_nr == 1 && s_nr_rsrp == 1 && (s_nr_ch + 0) > 0) {
					nch = s_nr_ch + 0
					if (nch >= 499200 && nch <= 537999) s_nr_b = "n41"
					else if (nch >= 620000 && nch <= 653333) s_nr_b = "n78"
					else if (nch >= 653334 && nch <= 693333) s_nr_b = "n77"
					else if (nch >= 693334 && nch <= 733333) s_nr_b = "n79"
					else if (nch >= 422000 && nch <= 434000) s_nr_b = "n1"
					else if (nch >= 361000 && nch <= 376000) s_nr_b = "n3"
					else if (nch >= 460000 && nch <= 480000) s_nr_b = "n40"
					else if (nch >= 185000 && nch <= 192000) s_nr_b = "n8"
					else if (nch >= 151600 && nch <= 160600) s_nr_b = "n28"
					if (s_nr_b != "" && s_nr_noband == 1) s_nr_bw = ""
				}
				if (s_lte_b != "") printf "PCC|4G LTE|%s|%s|%s||||\n", s_lte_b, s_lte_bw, s_lte_ch
				for (i = 1; i <= s_scc_cnt; i++) printf "%s|4G LTE|%s|%s|||||\n", s_scc_id[i], s_scc_b[i], s_scc_bw[i]
				if (s_nr_b != "") printf "%s|5G NR|%s|%s|%s||||\n", (s_lte_b != "" ? "SCC" : "PCC"), s_nr_b, s_nr_bw, s_nr_ch
			} else if (vendor == "foxconn") {
				if (fx_lte_b != "") printf "PCC|4G LTE|%s|%s|||||\n", fx_lte_b, fx_lte_bw
				for (i = 1; i <= fx_scc_cnt; i++) printf "SCC%d|4G LTE|%s|%s|||||\n", i, fx_scc_b[i], fx_scc_bw[i]
				if (fx_nr_b != "") printf "%s|5G NR|%s|%s|||||\n", (fx_lte_b != "" ? "SCC" : "PCC"), fx_nr_b, fx_nr_bw
			}
		}
	'
}

# Serialize dd_parse_ca_carriers lines into 3 lines:
#   Line 1: JSON array [{"role":...,"rat":...,"band":...,"bw_mhz":...,"arfcn":...,"pci":...,"rsrp":...,"sinr":...}]
#   Line 2: Total aggregated bandwidth MHz (numeric string or empty)
#   Line 3: Human summary (e.g. "B3 (20MHz) + B1 (20MHz) + n78 (100MHz)")
dd_ca_carriers_to_json() {
	awk -F'|' '
		BEGIN { n = 0; tot = 0; json = "["; sum = "" }
		NF >= 3 && $3 != "" {
			role=$1; rat=$2; band=$3; bw=$4; arfcn=$5; pci=$6; rsrp=$7; rsrq=$8; sinr=$9
			gsub(/[^A-Za-z0-9._ -]/, "", role); gsub(/[^A-Za-z0-9._ -]/, "", rat)
			gsub(/[^A-Za-z0-9]/, "", band); gsub(/[^0-9.]/, "", bw)
			gsub(/[^0-9]/, "", arfcn); gsub(/[^0-9]/, "", pci)
			gsub(/[^0-9.-]/, "", rsrp); gsub(/[^0-9.-]/, "", rsrq); gsub(/[^0-9.-]/, "", sinr)
			if (n > 0) json = json ","
			json = json sprintf("{\"role\":\"%s\",\"rat\":\"%s\",\"band\":\"%s\",\"bw_mhz\":\"%s\",\"arfcn\":\"%s\",\"pci\":\"%s\",\"rsrp\":\"%s\",\"rsrq\":\"%s\",\"sinr\":\"%s\"}", role, rat, band, bw, arfcn, pci, rsrp, rsrq, sinr)
			lbl = band (bw != "" ? " (" bw "MHz)" : "")
			sum = (sum == "" ? lbl : sum " + " lbl)
			if (bw ~ /^[0-9]+(\.[0-9]+)?$/) { tot += (bw + 0); known++ }
			n++
		}
		END {
			json = json "]"
			tot_s = (tot > 0) ? ((tot == int(tot)) ? sprintf("%d", tot) : sprintf("%.1f", tot)) : ""
			bw_complete = (n > 0 && known == n) ? 1 : 0
			printf "%s\n%s\n%s\n%d|%d|%d\n", json, tot_s, sum, bw_complete, known + 0, n
		}
	'
}

dd_vendor_rf_cmds() {
	case "$1" in
		huawei)   printf 'AT^HCSQ?;^HFREQINFO?|AT^CHIPTEMP?\n' ;;
		simcom)   printf 'AT+CPSI?|AT+CPMUTEMP\n' ;;
		foxconn)  printf 'AT^DEBUG?|AT^TEMP?\n' ;;
		telit)    printf 'AT#RFSTS|AT#TEMPMON=1\n' ;;
		meig)     printf 'AT+SGCELLINFOEX?|AT+TEMP\n' ;;
		thales)   printf 'AT^SMONI|AT^SCTM?\n' ;;
		gosuncn)  printf 'AT+ZCELLINFO?|AT+ZTEMP?\n' ;;
		neoway)   printf 'AT+CESQ|\n' ;;
		openluat) printf 'AT+CESQ|\n' ;;
		*)        printf 'AT+CESQ|\n' ;;
	esac
}

dd_vendor_ca_cmd() {
	case "$1" in
		quectel) printf 'AT+QCAINFO\n' ;;
		fibocom) printf 'AT+GTCAINFO?\n' ;;
		sierra)  printf 'AT!GSTATUS?\n' ;;
		huawei)  printf 'AT^HFREQINFO?\n' ;;
		foxconn) printf 'AT^DEBUG?\n' ;;
		simcom)  printf 'AT+CPSI?\n' ;;
		telit)   printf 'AT#CAINFOEXT?\n' ;;
		meig)    printf 'AT+SGCELLINFOEX?\n' ;;
		*)       return 1 ;;
	esac
}

# Vendor-aware GNSS/GPS AT commands: dd_gnss_cmd <vendor> <status|enable|disable|loc>
dd_gnss_cmd() {
	local v="$1" act="$2"
	case "$v:$act" in
		quectel:status|meig:status)   printf 'AT+QGPS?\n' ;;
		quectel:enable|meig:enable)   printf 'AT+QGPS=1\n' ;;
		quectel:disable|meig:disable) printf 'AT+QGPS=0\n' ;;
		quectel:loc|meig:loc)         printf 'AT+QGPSLOC=2\n' ;;
		fibocom:status)               printf 'AT+GTGPSPOWER?\n' ;;
		fibocom:enable)               printf 'AT+GTGPSPOWER=1\n' ;;
		fibocom:disable)              printf 'AT+GTGPSPOWER=0\n' ;;
		fibocom:loc)                  printf 'AT+GTGPS?\n' ;;
		sierra:status)                printf 'AT!GPSSTATUS?\n' ;;
		sierra:enable)                printf 'AT!GPSAUTOSTART=1\n' ;;
		sierra:disable)               printf 'AT!GPSAUTOSTART=0\n' ;;
		sierra:loc)                   printf 'AT!GPSLOC?\n' ;;
		simcom:status)                printf 'AT+CGPS?\n' ;;
		simcom:enable)                printf 'AT+CGPS=1\n' ;;
		simcom:disable)               printf 'AT+CGPS=0\n' ;;
		simcom:loc)                   printf 'AT+CGPSINFO\n' ;;
		telit:status)                 printf 'AT$GPSP?\n' ;;
		telit:enable)                 printf 'AT$GPSP=1\n' ;;
		telit:disable)                printf 'AT$GPSP=0\n' ;;
		telit:loc)                    printf 'AT$GPSACP\n' ;;
		*) return 1 ;;
	esac
}

# Parse real GNSS coordinates without ever fabricating a fix.
# Output: fix(0|1)|lat|lon|alt|speed_kmh|sats|utc
dd_parse_gnss_loc() {
	local vendor="$1" raw="${2:-}"
	[ -n "$raw" ] || { printf '0||||||\n'; return 0; }
	printf '%s\n' "$raw" | tr -d '\r' | awk -v vendor="$vendor" '
		function nmea_to_deg(val, hemi, d, m, deg) {
			if (val !~ /^[0-9]+\.[0-9]+$/) return ""
			deg = int((val + 0) / 100)
			m = (val + 0) - (deg * 100)
			d = deg + (m / 60.0)
			if (hemi == "S" || hemi == "W") d = -d
			return sprintf("%.6f", d)
		}
		/\+QGPSLOC:/ {
			line = $0; sub(/^.*\+QGPSLOC:[[:space:]]*/, "", line); gsub(/[[:space:]]/, "", line)
			n = split(line, a, ",")
			if (n >= 5 && a[2] ~ /^-?[0-9]+\.[0-9]+$/ && a[3] ~ /^-?[0-9]+\.[0-9]+$/) {
				printf "1|%s|%s|%s|%s|%s|%s\n", a[2], a[3], (n>=5?a[5]:""), (n>=8?a[8]:""), (n>=11?a[11]:""), a[1]
				found = 1; exit
			}
		}
		/\+CGPSINFO:/ {
			line = $0; sub(/^.*\+CGPSINFO:[[:space:]]*/, "", line); gsub(/[[:space:]]/, "", line)
			n = split(line, a, ",")
			if (n >= 4 && a[1] != "" && a[3] != "") {
				lat = nmea_to_deg(a[1], a[2])
				lon = nmea_to_deg(a[3], a[4])
				if (lat != "" && lon != "") {
					spd = (n>=8 && a[8]~/^[0-9.]+$/) ? sprintf("%.1f", (a[8]+0)*1.852) : ""
					printf "1|%s|%s|%s|%s||%s\n", lat, lon, (n>=7?a[7]:""), spd, (n>=6?a[6]:"")
					found = 1; exit
				}
			}
		}
		/^\$G[NP]GGA,/ {
			n = split($0, a, ",")
			if (n >= 10 && (a[7]+0) > 0 && a[3] != "" && a[5] != "") {
				lat = nmea_to_deg(a[3], a[4])
				lon = nmea_to_deg(a[5], a[6])
				if (lat != "" && lon != "") {
					printf "1|%s|%s|%s||%s|%s\n", lat, lon, a[10], a[8], a[2]
					found = 1; exit
				}
			}
		}
		/^Lat:/ {
			if (match($0, /[0-9]+[[:space:]]+Deg[[:space:]]+[0-9]+[[:space:]]+Min[[:space:]]+[0-9.]+[[:space:]]+Sec[[:space:]]+[NS]/)) {
				s = substr($0, RSTART, RLENGTH); split(s, p, /[[:space:]]+/)
				d = p[1] + (p[3]/60.0) + (p[5]/3600.0)
				if (p[7] == "S") d = -d
				s_lat = sprintf("%.6f", d)
			}
		}
		/^Lon:/ {
			if (match($0, /[0-9]+[[:space:]]+Deg[[:space:]]+[0-9]+[[:space:]]+Min[[:space:]]+[0-9.]+[[:space:]]+Sec[[:space:]]+[EW]/)) {
				s = substr($0, RSTART, RLENGTH); split(s, p, /[[:space:]]+/)
				d = p[1] + (p[3]/60.0) + (p[5]/3600.0)
				if (p[7] == "W") d = -d
				s_lon = sprintf("%.6f", d)
			}
		}
		/^Altitude:/ { if (match($0, /-?[0-9.]+/)) s_alt = substr($0, RSTART, RLENGTH) }
		END {
			if (!found) {
				if (s_lat != "" && s_lon != "") printf "1|%s|%s|%s|||\n", s_lat, s_lon, s_alt
				else printf "0||||||\n"
			}
		}
	'
}

# Strict cell-lock parameter validation (PCI 0 is VALID for both LTE and NR!).
# Outputs "ok|" or "error|<reason>".
dd_cell_lock_validate() {
	local rat="$1" pci="$2" arfcn="$3" scs="${4:-}" band="${5:-}"
	rat=$(printf '%s' "$rat" | tr 'A-Z' 'a-z')
	case "$rat" in
		lte|4g)
			case "$pci" in ''|*[!0-9]*) printf 'error|LTE PCI phải là số nguyên 0..503\n'; return 1 ;; esac
			[ "$pci" -ge 0 ] && [ "$pci" -le 503 ] || { printf 'error|LTE PCI phải trong khoảng 0..503\n'; return 1; }
			case "$arfcn" in ''|*[!0-9]*) printf 'error|LTE EARFCN phải là số nguyên 0..262143\n'; return 1 ;; esac
			[ "$arfcn" -ge 0 ] && [ "$arfcn" -le 262143 ] || { printf 'error|LTE EARFCN phải trong khoảng 0..262143\n'; return 1; }
			printf 'ok|lte\n'
			return 0
			;;
		nr|nr5g|nr_sa|5g|5g_sa)
			case "$pci" in ''|*[!0-9]*) printf 'error|5G NR PCI phải là số nguyên 0..1007\n'; return 1 ;; esac
			[ "$pci" -ge 0 ] && [ "$pci" -le 1007 ] || { printf 'error|5G NR PCI phải trong khoảng 0..1007\n'; return 1; }
			case "$arfcn" in ''|*[!0-9]*) printf 'error|5G NR-ARFCN phải là số nguyên 1..3279165\n'; return 1 ;; esac
			[ "$arfcn" -ge 1 ] && [ "$arfcn" -le 3279165 ] || { printf 'error|5G NR-ARFCN phải trong khoảng 1..3279165\n'; return 1; }
			case "$scs" in
				15|30|60|120) ;;
				*) printf 'error|5G NR bắt buộc khai báo SCS (15, 30, 60 hoặc 120 kHz) — cấm tự suy đoán mặc định!\n'; return 1 ;;
			esac
			case "$band" in ''|*[!0-9]*) printf 'error|5G NR bắt buộc khai báo NR Band (1..512) — cấm tự mặc định n41!\n'; return 1 ;; esac
			[ "$band" -ge 1 ] && [ "$band" -le 512 ] || { printf 'error|5G NR Band phải trong khoảng 1..512\n'; return 1; }
			printf 'ok|nr\n'
			return 0
			;;
		*)
			printf 'error|RAT không hợp lệ (chỉ hỗ trợ lte hoặc nr)\n'
			return 1
			;;
	esac
}

# Build exact vendor cell-lock AT command without fabricating missing NR defaults.
# Usage: dd_cell_lock_encode <vendor> <subfamily> <rat> <pci> <arfcn> [scs_khz] [nr_band]
dd_cell_lock_encode() {
	local vendor="$1" sub="$2" rat="$3" pci="$4" arfcn="$5" scs="${6:-}" band="${7:-}"
	dd_cell_lock_validate "$rat" "$pci" "$arfcn" "$scs" "$band" >/dev/null || return 1
	rat=$(printf '%s' "$rat" | tr 'A-Z' 'a-z')
	case "$vendor:$sub:$rat" in
		quectel:unisoc:lte|quectel:unisoc:4g)
			printf 'AT+QNWLOCK="common/lte",1,%s,%s\n' "$arfcn" "$pci"
			;;
		quectel:*:lte|quectel:*:4g)
			printf 'AT+QNWLOCK="common/4g",1,%s,%s\n' "$arfcn" "$pci"
			;;
		quectel:*:nr|quectel:*:nr5g|quectel:*:nr_sa|quectel:*:5g|quectel:*:5g_sa)
			printf 'AT+QNWLOCK="common/5g",%s,%s,%s,%s\n' "$pci" "$arfcn" "$scs" "$band"
			;;
		fibocom:*:lte|fibocom:*:4g)
			printf 'AT+GTCELLLOCK=1,0,0,%s,%s\n' "$arfcn" "$pci"
			;;
		fibocom:*:nr|fibocom:*:nr5g|fibocom:*:nr_sa|fibocom:*:5g|fibocom:*:5g_sa)
			printf 'AT+GTCELLLOCK=1,1,0,%s,%s\n' "$arfcn" "$pci"
			;;
		simcom:*:lte|simcom:*:4g)
			# SIMCom AT+CCELLCFG=1,<pci>,<earfcn> (PCI BEFORE EARFCN! CNMP set separately!)
			printf 'AT+CCELLCFG=1,%s,%s\n' "$pci" "$arfcn"
			;;
		simcom:*:nr|simcom:*:nr5g|simcom:*:nr_sa|simcom:*:5g|simcom:*:5g_sa)
			# SIMCom AT+C5GCELLCFG="pci",<pci>,<arfcn>,<scs>,<band>
			printf 'AT+C5GCELLCFG="pci",%s,%s,%s,%s\n' "$pci" "$arfcn" "$scs" "$band"
			;;
		gosuncn:*:lte|gosuncn:*:4g)
			# Gosuncn AT+ZLOCKCELL=1,1,<earfcn>,<pci> (EARFCN BEFORE PCI!)
			printf 'AT+ZLOCKCELL=1,1,%s,%s\n' "$arfcn" "$pci"
			;;
		gosuncn:*:nr|gosuncn:*:nr5g|gosuncn:*:nr_sa|gosuncn:*:5g|gosuncn:*:5g_sa)
			local _gscs=""
			case "$scs" in 15) _gscs=0 ;; 30) _gscs=1 ;; 60) _gscs=2 ;; 120) _gscs=3 ;; *) return 1 ;; esac
			printf 'AT+ZLOCKCELL=1,2,%s,%s,%s,%s\n' "$arfcn" "$pci" "$_gscs" "$band"
			;;
		*)
			return 1
			;;
	esac
}

# Return "<query_cmd>|<unlock_cmd>" for a vendor+rat cell-lock family.
dd_cell_lock_query_unlock() {
	local vendor="$1" sub="$2" rat="$3"
	rat=$(printf '%s' "$rat" | tr 'A-Z' 'a-z')
	case "$vendor:$sub:$rat" in
		quectel:unisoc:lte|quectel:unisoc:4g) printf 'AT+QNWLOCK="common/lte"|AT+QNWLOCK="common/lte",0\n' ;;
		quectel:*:lte|quectel:*:4g)           printf 'AT+QNWLOCK="common/4g"|AT+QNWLOCK="common/4g",0\n' ;;
		quectel:*:nr*)                        printf 'AT+QNWLOCK="common/5g"|AT+QNWLOCK="common/5g",0\n' ;;
		fibocom:*:*)                          printf 'AT+GTCELLLOCK?|AT+GTCELLLOCK=0\n' ;;
		simcom:*:lte|simcom:*:4g)             printf 'AT+CCELLCFG?|AT+CCELLCFG=0\n' ;;
		simcom:*:nr*)                         printf 'AT+C5GCELLCFG?|AT+C5GCELLCFG="unlock"\n' ;;
		gosuncn:*:*)                          printf 'AT+ZLOCKCELL?|AT+ZLOCKCELL=0\n' ;;
		*) return 1 ;;
	esac
}

# Verify exact vendor cell-lock tuple readback (allows valid LTE/NR PCI=0; rejects unlocked '0' grammar).
# Usage: dd_cell_lock_verify_readback <vendor> <sub> <rat> <pci> <arfcn> <scs> <band> <raw_resp>
dd_cell_lock_verify_readback() {
	local vendor="$1" sub="$2" rat="$3" pci="$4" arfcn="$5" scs="${6:-}" band="${7:-}" raw="${8:-}"
	[ -n "$raw" ] || return 1
	raw=$(printf '%s\n' "$raw" | tr -d '\r')
	rat=$(printf '%s' "$rat" | tr 'A-Z' 'a-z')
	case "$vendor:$sub:$rat" in
		quectel:unisoc:lte|quectel:unisoc:4g)
			printf '%s\n' "$raw" | awk -F',' -v e="$arfcn" -v p="$pci" '
				/^\+QNWLOCK:[[:space:]]*"common\/lte"[[:space:]]*,/ {
					if (NF != 4) exit 1
					m=$2; a=$3; pc=$4
					gsub(/[[:space:]"]+/, "", m); gsub(/[[:space:]"]+/, "", a); gsub(/[[:space:]"]+/, "", pc)
					if (m == "1" && a ~ /^[0-9]+$/ && pc ~ /^[0-9]+$/ && (a+0) == (e+0) && (pc+0) == (p+0)) { ok=1; exit 0 }
					exit 1
				}
				END { exit ok ? 0 : 1 }
			'
			;;
		quectel:*:lte|quectel:*:4g)
			printf '%s\n' "$raw" | awk -F',' -v e="$arfcn" -v p="$pci" '
				/^\+QNWLOCK:[[:space:]]*"common\/4g"[[:space:]]*,/ {
					if (NF != 4) exit 1
					m=$2; a=$3; pc=$4
					gsub(/[[:space:]"]+/, "", m); gsub(/[[:space:]"]+/, "", a); gsub(/[[:space:]"]+/, "", pc)
					if (m == "1" && a ~ /^[0-9]+$/ && pc ~ /^[0-9]+$/ && (a+0) == (e+0) && (pc+0) == (p+0)) { ok=1; exit 0 }
					exit 1
				}
				END { exit ok ? 0 : 1 }
			'
			;;
		quectel:*:nr|quectel:*:nr5g|quectel:*:nr_sa|quectel:*:5g|quectel:*:5g_sa)
			printf '%s\n' "$raw" | awk -F',' -v p="$pci" -v a="$arfcn" -v s="$scs" -v b="$band" '
				/^\+QNWLOCK:[[:space:]]*"common\/5g"[[:space:]]*,/ {
					if (NF != 5) exit 1
					pc=$2; ar=$3; sc=$4; bd=$5
					gsub(/[[:space:]"]+/, "", pc); gsub(/[[:space:]"]+/, "", ar); gsub(/[[:space:]"]+/, "", sc); gsub(/[[:space:]"]+/, "", bd)
					if (pc ~ /^[0-9]+$/ && ar ~ /^[0-9]+$/ && sc ~ /^[0-9]+$/ && bd ~ /^[0-9]+$/ &&
					    (pc+0) == (p+0) && (ar+0) == (a+0) && (sc+0) == (s+0) && (bd+0) == (b+0)) { ok=1; exit 0 }
					exit 1
				}
				END { exit ok ? 0 : 1 }
			'
			;;
		fibocom:*:lte|fibocom:*:4g)
			printf '%s\n' "$raw" | awk -F',' -v e="$arfcn" -v p="$pci" '
				/\+GTCELLLOCK:/ {
					sub(/^.*\+GTCELLLOCK:[[:space:]]*/, "")
					if (NF < 5) exit 1
					en=$1; rt=$2; ar=$4; pc=$5
					gsub(/[[:space:]"]+/, "", en); gsub(/[[:space:]"]+/, "", rt); gsub(/[[:space:]"]+/, "", ar); gsub(/[[:space:]"]+/, "", pc)
					if (en == "1" && rt == "0" && ar ~ /^[0-9]+$/ && pc ~ /^[0-9]+$/ && (ar+0) == (e+0) && (pc+0) == (p+0)) { ok=1; exit 0 }
					exit 1
				}
				END { exit ok ? 0 : 1 }
			'
			;;
		fibocom:*:nr|fibocom:*:nr5g|fibocom:*:nr_sa|fibocom:*:5g|fibocom:*:5g_sa)
			printf '%s\n' "$raw" | awk -F',' -v e="$arfcn" -v p="$pci" '
				/\+GTCELLLOCK:/ {
					sub(/^.*\+GTCELLLOCK:[[:space:]]*/, "")
					if (NF < 5) exit 1
					en=$1; rt=$2; ar=$4; pc=$5
					gsub(/[[:space:]"]+/, "", en); gsub(/[[:space:]"]+/, "", rt); gsub(/[[:space:]"]+/, "", ar); gsub(/[[:space:]"]+/, "", pc)
					if (en == "1" && rt == "1" && ar ~ /^[0-9]+$/ && pc ~ /^[0-9]+$/ && (ar+0) == (e+0) && (pc+0) == (p+0)) { ok=1; exit 0 }
					exit 1
				}
				END { exit ok ? 0 : 1 }
			'
			;;
		simcom:*:lte|simcom:*:4g)
			# +CCELLCFG: 1,<pci>,<earfcn> (PCI BEFORE EARFCN)
			printf '%s\n' "$raw" | awk -F',' -v p="$pci" -v e="$arfcn" '
				/\+CCELLCFG:/ {
					sub(/^.*\+CCELLCFG:[[:space:]]*/, "")
					if (NF < 3) exit 1
					en=$1; pc=$2; ar=$3
					gsub(/[[:space:]"]+/, "", en); gsub(/[[:space:]"]+/, "", pc); gsub(/[[:space:]"]+/, "", ar)
					if (en == "1" && pc ~ /^[0-9]+$/ && ar ~ /^[0-9]+$/ && (pc+0) == (p+0) && (ar+0) == (e+0)) { ok=1; exit 0 }
					exit 1
				}
				END { exit ok ? 0 : 1 }
			'
			;;
		simcom:*:nr|simcom:*:nr5g|simcom:*:nr_sa|simcom:*:5g|simcom:*:5g_sa)
			# +C5GCELLCFG: "pci",<pci>,<arfcn>,<scs>,<band>
			printf '%s\n' "$raw" | awk -F',' -v p="$pci" -v e="$arfcn" -v s="$scs" -v b="$band" '
				/\+C5GCELLCFG:/ {
					sub(/^.*\+C5GCELLCFG:[[:space:]]*/, "")
					if (NF < 5) exit 1
					m=$1; pc=$2; ar=$3; sc=$4; bd=$5
					gsub(/[[:space:]"]+/, "", m); gsub(/[[:space:]"]+/, "", pc); gsub(/[[:space:]"]+/, "", ar)
					gsub(/[[:space:]"]+/, "", sc); gsub(/[[:space:]"]+/, "", bd)
					if (tolower(m) == "pci" && pc ~ /^[0-9]+$/ && ar ~ /^[0-9]+$/ && sc ~ /^[0-9]+$/ && bd ~ /^[0-9]+$/ &&
					    (pc+0) == (p+0) && (ar+0) == (e+0) && (sc+0) == (s+0) && (bd+0) == (b+0)) { ok=1; exit 0 }
					exit 1
				}
				END { exit ok ? 0 : 1 }
			'
			;;
		gosuncn:*:lte|gosuncn:*:4g)
			# Accepts tuple (+ZLOCKCELL: 1,1,<earfcn>,<pci>) OR named fields (earfcn:<e>,pci:<p>)
			printf '%s\n' "$raw" | awk -v e="$arfcn" -v p="$pci" '
				/\+ZLOCKCELL:/ {
					line=$0; sub(/^.*\+ZLOCKCELL:[[:space:]]*/, "", line)
					if (line ~ /earfcn:/ && line ~ /pci:/) {
						ea=""; pc=""
						if (match(line, /earfcn:[[:space:]]*[0-9]+/)) { ea=substr(line,RSTART,RLENGTH); sub(/[^0-9]+/,"",ea) }
						if (match(line, /pci:[[:space:]]*[0-9]+/)) { pc=substr(line,RSTART,RLENGTH); sub(/[^0-9]+/,"",pc) }
						if (ea != "" && pc != "" && (ea+0) == (e+0) && (pc+0) == (p+0)) { ok=1; exit 0 }
						exit 1
					}
					n=split(line, a, ",")
					if (n < 4) exit 1
					for(i=1;i<=4;i++) gsub(/[[:space:]"]+/, "", a[i])
					if (a[1] == "1" && a[2] == "1" && a[3] ~ /^[0-9]+$/ && a[4] ~ /^[0-9]+$/ && (a[3]+0) == (e+0) && (a[4]+0) == (p+0)) { ok=1; exit 0 }
					exit 1
				}
				END { exit ok ? 0 : 1 }
			'
			;;
		gosuncn:*:nr|gosuncn:*:nr5g|gosuncn:*:nr_sa|gosuncn:*:5g|gosuncn:*:5g_sa)
			local _gscs=""
			case "$scs" in 15) _gscs=0 ;; 30) _gscs=1 ;; 60) _gscs=2 ;; 120) _gscs=3 ;; *) return 1 ;; esac
			printf '%s\n' "$raw" | awk -v e="$arfcn" -v p="$pci" -v s="$_gscs" -v b="$band" '
				/\+ZLOCKCELL:/ {
					line=$0; sub(/^.*\+ZLOCKCELL:[[:space:]]*/, "", line)
					if (line ~ /pci:/ && (line ~ /earfcn:/ || line ~ /narfcn:/ || line ~ /arfcn:/)) {
						ea=""; pc=""; sc=""; bd=""
						if (match(line, /(narfcn|earfcn|arfcn):[[:space:]]*[0-9]+/)) { ea=substr(line,RSTART,RLENGTH); sub(/.*:/,"",ea); gsub(/[[:space:]]+/,"",ea) }
						if (match(line, /pci:[[:space:]]*[0-9]+/)) { pc=substr(line,RSTART,RLENGTH); sub(/.*:/,"",pc); gsub(/[[:space:]]+/,"",pc) }
						if (match(line, /scs:[[:space:]]*[0-9]+/)) { sc=substr(line,RSTART,RLENGTH); sub(/.*:/,"",sc); gsub(/[[:space:]]+/,"",sc) }
						if (match(line, /band:[[:space:]]*[0-9]+/)) { bd=substr(line,RSTART,RLENGTH); sub(/.*:/,"",bd); gsub(/[[:space:]]+/,"",bd) }
						if (ea != "" && pc != "" && sc != "" && bd != "" && (ea+0)==(e+0) && (pc+0)==(p+0) && (sc+0)==(s+0) && (bd+0)==(b+0)) { ok=1; exit 0 }
						exit 1
					}
					n=split(line, a, ",")
					if (n < 6) exit 1
					for(i=1;i<=6;i++) gsub(/[[:space:]"]+/, "", a[i])
					if (a[1] == "1" && a[2] == "2" && a[3] ~ /^[0-9]+$/ && a[4] ~ /^[0-9]+$/ && a[5] ~ /^[0-9]+$/ && a[6] ~ /^[0-9]+$/ &&
					    (a[3]+0)==(e+0) && (a[4]+0)==(p+0) && (a[5]+0)==(s+0) && (a[6]+0)==(b+0)) { ok=1; exit 0 }
					exit 1
				}
				END { exit ok ? 0 : 1 }
			'
			;;
		*)
			return 1
			;;
	esac
}

# Map target Linux kernel driver required before switching USB composition.
dd_usb_mode_driver() {
	case "$1" in
		qmi)   printf 'qmi_wwan\n' ;;
		mbim)  printf 'cdc_mbim\n' ;;
		ecm)   printf 'cdc_ether\n' ;;
		ncm)   printf 'cdc_ncm\n' ;;
		rndis) printf 'rndis_host\n' ;;
		*)     return 1 ;;
	esac
}

# Return "<query_cmd>|<set_cmd>|<needs_reboot>" for USB composition switching.
dd_usb_mode_cmd() {
	local vendor="$1" sub="$2" mode="$3"
	case "$vendor" in
		quectel)
			local val=""
			case "$sub:$mode" in
				unisoc:ecm) val=1 ;; unisoc:rndis) val=3 ;; unisoc:mbim) val=2 ;; unisoc:ncm) val=5 ;;
				*:qmi) val=0 ;; *:ecm) val=1 ;; *:mbim) val=2 ;; *:rndis) val=3 ;; *:ncm) val=5 ;;
				*) return 1 ;;
			esac
			printf 'AT+QCFG="usbnet"|AT+QCFG="usbnet",%s|1\n' "$val"
			;;
		fibocom)
			local fv=""
			case "$sub:$mode" in
				mediatek:rndis) fv=41 ;; mediatek:mbim) fv=40 ;;
				*:qmi) fv=17 ;; *:mbim) fv=30 ;; *:ecm) fv=18 ;; *:rndis) fv=24 ;; *:ncm) fv=36 ;;
				*) return 1 ;;
			esac
			printf 'AT+GTUSBMODE?|AT+GTUSBMODE=%s|1\n' "$fv"
			;;
		simcom)
			local sv=""
			case "$mode" in
				rndis) sv=9011,1,1 ;; ecm) sv=9018,1,1 ;; qmi) sv=9001,1,1 ;; mbim) sv=9003,1,1 ;;
				*) return 1 ;;
			esac
			printf 'AT+CUSBPIDSWITCH?|AT+CUSBPIDSWITCH=%s|1\n' "$sv"
			;;
		telit)
			local tv=""
			case "$mode" in
				qmi) tv=0 ;; ecm) tv=1 ;; mbim) tv=2 ;; rndis) tv=3 ;;
				*) return 1 ;;
			esac
			printf 'AT#USBCFG?|AT#USBCFG=%s|1\n' "$tv"
			;;
		sierra)
			local sr=""
			case "$mode" in
				mbim) sr=1,1,100D ;; qmi) sr=1,1,10D ;;
				*) return 1 ;;
			esac
			printf 'AT!USBCOMP?|AT!USBCOMP=%s|1\n' "$sr"
			;;
		foxconn)
			local fx=""
			case "$mode" in
				mbim) fx=1 ;; qmi) fx=2 ;; ecm) fx=3 ;;
				*) return 1 ;;
			esac
			printf 'AT^USBMODE?|AT^USBMODE=%s|1\n' "$fx"
			;;
		thales)
			# Verified MV32-W AT+SETCONFIG: 0=MBIM, 1=RmNet/QMI
			local th=""
			case "$mode" in
				mbim) th=0 ;; qmi) th=1 ;;
				*) return 1 ;;
			esac
			printf 'AT+SETCONFIG?|AT+SETCONFIG=%s|1\n' "$th"
			;;
		gosuncn)
			# Verified Gosuncn AT+ZSWITCH: 8=MBIM, e=ECM, r=RNDIS, x=QMI
			local gz=""
			case "$mode" in
				mbim) gz=8 ;; ecm) gz=e ;; rndis) gz=r ;; qmi) gz=x ;;
				*) return 1 ;;
			esac
			printf 'AT+ZSWITCH?|AT+ZSWITCH=%s|1\n' "$gz"
			;;
		*)
			return 1
			;;
	esac
}

# Return "<query_cmd>|<set_cmd>|<needs_reboot>" for Dual-SIM switching (slot = 1 or 2).
# Unproven query-only vendors (Telit AT#QSS?, SIMCom AT+SMSIMCFG?, Foxconn switch_slot?) stay DISABLED!
dd_sim_slot_cmd() {
	local vendor="$1" slot="$2"
	case "$slot" in 1|2) ;; *) return 1 ;; esac
	case "$vendor" in
		quectel) printf 'AT+QUIMSLOT?|AT+QUIMSLOT=%s|0\n' "$slot" ;;
		fibocom) printf 'AT+GTSETSIM?|AT+GTSETSIM=%s|0\n' "$slot" ;;
		sierra)  printf 'AT!UIMS?|AT!UIMS=%s|0\n' "$((slot - 1))" ;;
		huawei)  printf 'AT^HVSST?|AT^HVSST=%s,1|0\n' "$slot" ;;
		thales)  printf 'AT+SWITCH_SLOT?|AT+SWITCH_SLOT=%s|0\n' "$((slot - 1))" ;;
		*) return 1 ;;
	esac
}

# Server-resolved immutable READ-ONLY AT diagnostic preset map (never accepts raw command from browser!).
dd_vendor_preset_cmd() {
	local vendor="$1" pid="$2"
	case "$pid" in
		read_firmware)       printf 'ATI;+CGMR\n' ;;
		read_signal_quality)
			case "$vendor" in
				quectel) printf 'AT+QENG="servingcell"\n' ;;
				fibocom) printf 'AT+GTCCINFO?\n' ;;
				sierra)  printf 'AT!GSTATUS?\n' ;;
				huawei)  printf 'AT^HCSQ?;^HFREQINFO?\n' ;;
				simcom)  printf 'AT+CPSI?\n' ;;
				thales)  printf 'AT^DEBUG?\n' ;;
				gosuncn) printf 'AT+ZCELLINFO?\n' ;;
				*)       printf 'AT+CESQ\n' ;;
			esac
			;;
		read_registration)   printf 'AT+CREG?;+CEREG?;+C5GREG?\n' ;;
		read_ca_info)
			case "$vendor" in
				quectel) printf 'AT+QCAINFO\n' ;;
				fibocom) printf 'AT+GTCAINFO?\n' ;;
				sierra)  printf 'AT!GSTATUS?\n' ;;
				telit)   printf 'AT#CAINFOEXT?\n' ;;
				*)       printf 'AT+COPS?\n' ;;
			esac
			;;
		read_usb_mode)
			case "$vendor" in
				quectel) printf 'AT+QCFG="usbnet"\n' ;;
				fibocom) printf 'AT+GTUSBMODE?\n' ;;
				sierra)  printf 'AT!USBCOMP?\n' ;;
				simcom)  printf 'AT+CUSBCFG?\n' ;;
				thales)  printf 'AT+SETCONFIG?\n' ;;
				gosuncn) printf 'AT+ZSWITCH?\n' ;;
				telit)   printf 'AT#USBCFG?\n' ;;
				*)       return 1 ;;
			esac
			;;
		read_sim_slot)
			case "$vendor" in
				quectel) printf 'AT+QUIMSLOT?\n' ;;
				fibocom) printf 'AT+GTSETSIM?\n' ;;
				sierra)  printf 'AT!UIMS?\n' ;;
				simcom)  printf 'AT+SMSIMCFG?\n' ;;
				thales)  printf 'AT+SWITCH_SLOT?\n' ;;
				telit)   printf 'AT#QSS?\n' ;;
				*)       printf 'AT+CPIN?\n' ;;
			esac
			;;
		read_temp_volt)
			case "$vendor" in
				quectel) printf 'AT+QTEMP;+CBC\n' ;;
				fibocom) printf 'AT+MTSM=1;+CBC\n' ;;
				sierra)  printf 'AT!PCTEMP?;!PCVOLT?\n' ;;
				huawei)  printf 'AT^CHIPTEMP?\n' ;;
				simcom)  printf 'AT+CPMUTEMP;+CBC\n' ;;
				thales)  printf 'AT^TEMP?\n' ;;
				telit)   printf 'AT#TEMPSENS=2;#CBC\n' ;;
				gosuncn) printf 'AT+MTSM=1\n' ;;
				*)       printf 'AT+CBC\n' ;;
			esac
			;;
		*) return 1 ;;
	esac
}

# Map MCC/MNC + optional SPN to default APN (VN carriers, MVNOs when SPN matches, and common roaming PLMNs).
dd_smart_apn_lookup() {
	local imsi="$1" spn=""
	spn=$(printf '%s' "${2:-}" | tr 'A-Z' 'a-z')
	# SPN checked first so MVNOs sharing host MCC/MNC resolve accurately.
	case "$spn" in
		*wintel*|*reddi*)       printf 'm9-wintel\n'; return 0 ;;
		*itelecom*|*i-telecom*) printf 'e-internet\n'; return 0 ;;
		*vnsky*)                printf 'internet\n'; return 0 ;;
		*fpt*)                  printf 'fpt\n'; return 0 ;;
		*vietnamobile*)         printf 'internet\n'; return 0 ;;
		*viettel*)              printf 'v-internet\n'; return 0 ;;
		*mobifone*)             printf 'm-wap\n'; return 0 ;;
		*vinaphone*)            printf 'm3-world\n'; return 0 ;;
	esac
	case "$imsi" in
		45204*) printf 'v-internet\n' ;;
		45201*) printf 'm-wap\n' ;;
		45202*) printf 'm3-world\n' ;;
		45205*|45209*) printf 'internet\n' ;;
		45207*) printf 'm9-wintel\n' ;;
		45208*) printf 'e-internet\n' ;;
		# Common international roaming/travel PLMNs
		46000*|46002*|46004*|46007*|46008*) printf 'cmnet\n' ;;
		46001*|46006*|46009*) printf '3gnet\n' ;;
		46003*|46005*|46011*) printf 'ctnet\n' ;;
		52001*|52003*) printf 'internet\n' ;;
		52501*|52505*) printf 'e-ideas\n' ;;
		45400*|45402*|45412*|45419*) printf 'mobile\n' ;;
		44010*) printf 'spmode.ne.jp\n' ;;
		45005*|45008*) printf 'lte.sktelecom.com\n' ;;
		310410*) printf 'broadband\n' ;;
		310260*) printf 'fast.t-mobile.com\n' ;;
		23410*|23415*|23430*) printf 'internet\n' ;;
		*) printf '\n' ;;
	esac
}

# Reconcile persisted USB mode switch intent against live kernel driver/composition.
# Prints: "<status>|<target_mode>" where status is none | reconciled | pending | mismatch
dd_reconcile_usbmode_intent() {
	local slot_k="$1" card_id="$2" live_drv="$3"
	local idir="${DD_USBMODE_INTENT_DIR:-/tmp}" safe_k="" f="" tgt="" exp_cid="" ts=0 now=0 live_mode=""
	safe_k=$(printf '%s' "${slot_k:-default}" | tr -cd 'A-Za-z0-9_.-')
	[ -n "$safe_k" ] || safe_k="default"
	f="${idir}/duydoan5g_usbmode_intent_${safe_k}.json"
	if [ ! -f "$f" ] || [ -L "$f" ]; then
		printf 'none|\n'; return 0
	fi
	exp_cid=$(sed -nE 's/.*"card_id"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/p' "$f" 2>/dev/null | head -n 1)
	tgt=$(sed -nE 's/.*"target_mode"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/p' "$f" 2>/dev/null | head -n 1)
	ts=$(sed -nE 's/.*"ts"[[:space:]]*:[[:space:]]*([0-9]+).*/\1/p' "$f" 2>/dev/null | head -n 1)
	case "$ts" in ''|*[!0-9]*) ts=0 ;; esac
	if [ -n "$exp_cid" ] && { [ -z "$card_id" ] || [ "$exp_cid" != "$card_id" ]; }; then
		printf 'mismatch|%s\n' "$tgt"; return 1
	fi
	case "$(printf '%s' "$live_drv" | tr 'A-Z' 'a-z')" in
		cdc_mbim) live_mode="mbim" ;;
		qmi_wwan|qmi_wwan_q|qmi_wwan_f) live_mode="qmi" ;;
		cdc_ether) live_mode="ecm" ;;
		cdc_ncm|huawei_cdc_ncm) live_mode="ncm" ;;
		rndis_host) live_mode="rndis" ;;
		*) live_mode="" ;;
	esac
	if [ -n "$tgt" ] && [ "$live_mode" = "$tgt" ]; then
		local safe_cid="" safe_tgt="" safe_drv="" rec_f="" rec_tmp=""
		safe_cid=$(printf '%s' "$card_id" | tr -cd 'A-Za-z0-9_.:=-')
		safe_tgt=$(printf '%s' "$tgt" | tr -cd 'A-Za-z0-9_-')
		safe_drv=$(printf '%s' "$live_drv" | tr -cd 'A-Za-z0-9_.-')
		rec_f="${idir}/duydoan5g_usbmode_reconciled_${safe_k}.json"
		rec_tmp="${rec_f}.tmp.$$"
		now=$(date +%s 2>/dev/null || echo 0)
		if printf '{"slot_key":"%s","card_id":"%s","target_mode":"%s","driver":"%s","status":"reconciled","ts":%s}\n' \
			"$safe_k" "$safe_cid" "$safe_tgt" "$safe_drv" "$now" > "$rec_tmp" 2>/dev/null && mv -f "$rec_tmp" "$rec_f" 2>/dev/null; then
			rm -f "$f" 2>/dev/null || true
		else
			rm -f "$rec_tmp" 2>/dev/null || true
		fi
		printf 'reconciled|%s\n' "$tgt"; return 0
	fi
	now=$(date +%s 2>/dev/null || echo 0)
	if [ "$ts" -gt 0 ] && [ "$now" -ge "$ts" ] && [ $((now - ts)) -ge 120 ]; then
		printf 'mismatch|%s\n' "$tgt"; return 1
	fi
	printf 'pending|%s\n' "$tgt"; return 0
}
# [/VERIFIED-GOLDEN]
