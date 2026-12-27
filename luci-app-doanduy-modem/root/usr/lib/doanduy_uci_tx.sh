#!/bin/sh
# Shared transactional UCI, path-specific fsync, crontab, and rpcd refresh gate helpers.
# OpenWrt 25.12 BusyBox ash / POSIX sh compatible (non-blocking flock -x -n, zero bashisms, zero bare exec stderr clobber).
#
# Exit codes for doanduy_uci_tx_commit:
#   0 = published, file fsync OK, dir fsync OK (or EINVAL/ENOTSUP on dir)
#   1 = NOT published (live file unchanged: validation/overlap/absent-target failure)
#   2 = pre-mv helper/IO error (live file unchanged)
#   3 = published (mv succeeded), dir fsync returned real I/O error (NOT a rollback signal!)
#   4 = post-mv hash verification mismatch or retry failure after earlier mv (caller must reload from disk)
#   5 = post-mv overlap rollback succeeded (staged file was briefly live before preimage restoration; reload if needed)
#
# Exit codes for doanduy_uci_read_committed:
#   0 = read ok
#   1 = error (lock/stat/io/symlink)
#   2 = confirmed absent

DOANDUY_UCI_CFG_DIR="${DOANDUY_UCI_CFG_DIR:-/etc/config}"
DOANDUY_UCI_LOCK_DIR="${DOANDUY_UCI_LOCK_DIR:-/var/lock}"
DOANDUY_RUN_DIR="${DOANDUY_RUN_DIR:-/var/run/doanduy}"

doanduy_valid_pkg_name() {
	case "${1:-}" in
		''|[!A-Za-z0-9]*|*[!A-Za-z0-9_-]*) return 1 ;;
	esac
	return 0
}

# Real path-specific fsync(fd) with O_NOFOLLOW (and O_DIRECTORY for dirs when supported).
# Return codes: 0 = synced OK, 2 = EINVAL/ENOTSUP on directory fsync only, 1 = real error.
doanduy_fsync_path() {
	local _p="$1" _is_dir=0 _lrc=0
	[ -n "$_p" ] || return 1
	[ -e "$_p" ] || return 1
	[ ! -L "$_p" ] || return 1
	[ -d "$_p" ] && _is_dir=1
	if command -v lua >/dev/null 2>&1; then
		_DD_FSYNC_P="$_p" _DD_FSYNC_DIR="$_is_dir" lua -e '
			local ok, nixio = pcall(require, "nixio")
			if not ok or not nixio then os.exit(42) end
			local p = os.getenv("_DD_FSYNC_P")
			local is_dir = (os.getenv("_DD_FSYNC_DIR") == "1")
			if not p or p == "" then os.exit(1) end
			local lst = nixio.fs.lstat(p)
			if not lst or lst.type == "lnk" then os.exit(1) end
			if is_dir and lst.type ~= "dir" then os.exit(1) end
			local c = nixio.const or {}
			local oflags = nil
			local ok_nf, nf_flags = pcall(nixio.open_flags, "rdonly", "nofollow")
			if ok_nf and nf_flags then
				oflags = nf_flags
			else
				oflags = nixio.open_flags("rdonly")
				if nixio.bit and nixio.bit.bor and c.O_NOFOLLOW then
					oflags = nixio.bit.bor(oflags, c.O_NOFOLLOW)
				end
			end
			if is_dir then
				local ok_df, df_flags = pcall(nixio.open_flags, "rdonly", "nofollow", "directory")
				if ok_df and df_flags then
					oflags = df_flags
				elseif nixio.bit and nixio.bit.bor and c.O_DIRECTORY then
					oflags = nixio.bit.bor(oflags, c.O_DIRECTORY)
				end
			end
			local f, err, msg = nixio.open(p, oflags)
			if not f then os.exit(1) end
			local fst = f:stat()
			if not fst or fst.type == "lnk" or (is_dir and fst.type ~= "dir") or fst.dev ~= lst.dev or fst.ino ~= lst.ino then
				f:close()
				os.exit(1)
			end
			local s, serr = f:sync()
			f:close()
			if s ~= nil and s ~= false then os.exit(0) end
			local en = tonumber(serr) or 0
			if is_dir and (en == (c.EINVAL or 22) or en == (c.ENOTSUP or 95) or en == (c.EOPNOTSUPP or 95) or en == 22 or en == 95 or en == 45 or en == 122) then
				os.exit(2)
			end
			os.exit(1)
		' 2>/dev/null
		_lrc=$?
		[ "$_lrc" -eq 0 ] && return 0
		[ "$_lrc" -eq 2 ] && return 2
		[ "$_lrc" -ne 42 ] && return 1
	fi
	if command -v python3 >/dev/null 2>&1; then
		_DD_FSYNC_P="$_p" _DD_FSYNC_DIR="$_is_dir" python3 -c '
import errno, os, sys
p = os.environ.get("_DD_FSYNC_P", "")
is_dir = os.environ.get("_DD_FSYNC_DIR") == "1"
flags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0)
if is_dir:
    flags |= getattr(os, "O_DIRECTORY", 0)
try:
    fd = os.open(p, flags)
except OSError:
    sys.exit(1)
try:
    os.fsync(fd)
    sys.exit(0)
except OSError as e:
    if is_dir and e.errno in (errno.EINVAL, errno.ENOTSUP, getattr(errno, "EOPNOTSUPP", errno.ENOTSUP)):
        sys.exit(2)
    sys.exit(1)
finally:
    os.close(fd)
' 2>/dev/null
		_lrc=$?
		[ "$_lrc" -eq 0 ] && return 0
		[ "$_lrc" -eq 2 ] && return 2
		return 1
	fi
	if command -v perl >/dev/null 2>&1; then
		_DD_FSYNC_P="$_p" _DD_FSYNC_DIR="$_is_dir" perl -MPOSIX -e '
			my $p = $ENV{_DD_FSYNC_P} // "";
			my $is_dir = ($ENV{_DD_FSYNC_DIR} // "0") eq "1";
			exit(1) if $p eq "" || -l $p;
			my $nf = eval { POSIX::O_NOFOLLOW() } || 0;
			my $df = $is_dir ? (eval { POSIX::O_DIRECTORY() } || 0) : 0;
			my $fd = POSIX::open($p, &POSIX::O_RDONLY | $nf | $df);
			exit(1) unless defined $fd;
			my $r = POSIX::fsync($fd);
			my $e = $! + 0;
			POSIX::close($fd);
			exit(0) if defined $r;
			exit(2) if $is_dir && ($e == 22 || $e == 95 || $e == 45);
			exit(1);
		' 2>/dev/null
		_lrc=$?
		[ "$_lrc" -eq 0 ] && return 0
		[ "$_lrc" -eq 2 ] && return 2
		return 1
	fi
	if command -v ucode >/dev/null 2>&1; then
		_DD_FSYNC_P="$_p" _DD_FSYNC_DIR="$_is_dir" ucode -e '
			import * as fs from "fs";
			let p = getenv("_DD_FSYNC_P") || "";
			let is_dir = getenv("_DD_FSYNC_DIR") == "1";
			if (!p) exit(1);
			let lst = fs.lstat(p);
			if (!lst || lst.type == "symlink") exit(1);
			if (is_dir && lst.type != "directory") exit(1);
			let f = fs.open(p, "r");
			if (!f) exit(1);
			let ok = (type(f.sync) == "function") ? f.sync() : null;
			f.close();
			if (ok) exit(0);
			if (is_dir) exit(2);
			exit(1);
		' 2>/dev/null
		_lrc=$?
		[ "$_lrc" -eq 0 ] && return 0
		[ "$_lrc" -eq 2 ] && return 2
	fi
	if [ "${DOANDUY_ALLOW_GLOBAL_SYNC_FALLBACK:-0}" = "1" ] && command -v sync >/dev/null 2>&1; then
		sync 2>/dev/null
		return $?
	fi
	return 1
}

# Sync directory chain from leaf_dir up through stop_ancestor (inclusive).
# Always walks the FULL chain (never skipping existing dirs on retry!).
# Returns 0 on full sync (or proven dir EINVAL/ENOTSUP), 1 on real I/O error.
doanduy_fsync_dir_ancestors() {
	local _cur="$1" _stop="${2:-/}" _prev="" _rc=0
	[ -n "$_cur" ] || return 1
	while [ -n "$_cur" ] && [ "$_cur" != "$_prev" ]; do
		doanduy_fsync_path "$_cur"
		_rc=$?
		if [ "$_rc" -ne 0 ] && [ "$_rc" -ne 2 ]; then
			return 1
		fi
		[ "$_cur" = "$_stop" ] && break
		[ "$_cur" = "/" ] && break
		_prev="$_cur"
		_cur=$(dirname "$_cur")
	done
	return 0
}

doanduy_flock_wait_fd() {
	local _fd="$1" _mode="$2" _max="${3:-50}" _i=0
	if ! command -v flock >/dev/null 2>&1; then
		[ "${DOANDUY_NO_FLOCK_TEST:-0}" = "1" ] && return 0
		return 1
	fi
	while ! flock "-${_mode}" -n "$_fd" 2>/dev/null; do
		_i=$((_i + 1))
		[ "$_i" -ge "$_max" ] && return 1
		usleep 100000 2>/dev/null || sleep 1
	done
	return 0
}

doanduy_uci_canon_target() {
	local _raw="$1" _res=""
	[ -n "$_raw" ] || return 1
	if [ -L "$_raw" ]; then
		if command -v readlink >/dev/null 2>&1; then
			_res=$(readlink -f "$_raw" 2>/dev/null || true)
		fi
		if [ -z "$_res" ] && command -v realpath >/dev/null 2>&1; then
			_res=$(realpath "$_raw" 2>/dev/null || true)
		fi
		if [ -z "$_res" ] && command -v ucode >/dev/null 2>&1; then
			_res=$(ucode -e 'import { realpath } from "fs"; let r = realpath(ARGV[0]); if (r) print(r);' "$_raw" 2>/dev/null || true)
		fi
		[ -n "$_res" ] || return 1
		[ -f "$_res" ] || return 1
		printf '%s\n' "$_res"
		return 0
	fi
	if [ -e "$_raw" ]; then
		[ -f "$_raw" ] || return 1
		printf '%s\n' "$_raw"
		return 0
	fi
	printf '%s\n' "$_raw"
	return 0
}

doanduy_uci_stat_mode() {
	local _p="$1" _m=""
	[ -n "$_p" ] || return 1
	if command -v stat >/dev/null 2>&1; then
		_m=$(stat -L -c '%a' "$_p" 2>/dev/null || true)
	fi
	if [ -z "$_m" ] && command -v ucode >/dev/null 2>&1; then
		_m=$(ucode -e 'import { stat } from "fs"; let s = stat(ARGV[0]); if (s) printf("%o\n", s.mode & 07777);' "$_p" 2>/dev/null || true)
	fi
	if [ -z "$_m" ] && command -v lua >/dev/null 2>&1; then
		_m=$(_DD_ST_P="$_p" lua -e 'local ok,n=pcall(require,"nixio"); if ok and n then local s=n.fs.stat(os.getenv("_DD_ST_P") or ""); if s and s.modestr then local function oct(t) local m=0; if t:sub(1,1)=="r" then m=m+4 end; if t:sub(2,2)=="w" then m=m+2 end; local x=t:sub(3,3); if x=="x" or x=="s" or x=="t" then m=m+1 end; return m end; local ms=s.modestr; local sp=0; if ms:sub(4,4)=="s" or ms:sub(4,4)=="S" then sp=sp+4 end; if ms:sub(7,7)=="s" or ms:sub(7,7)=="S" then sp=sp+2 end; if ms:sub(10,10)=="t" or ms:sub(10,10)=="T" then sp=sp+1 end; print((sp>0 and tostring(sp) or "")..tostring(oct(ms:sub(2,4)))..tostring(oct(ms:sub(5,7)))..tostring(oct(ms:sub(8,10)))) end end' 2>/dev/null || true)
	fi
	case "$_m" in
		''|*[!0-7]*) return 1 ;;
	esac
	printf '%s\n' "$_m"
	return 0
}

doanduy_uci_stat_devino() {
	local _p="$1" _out=""
	[ -n "$_p" ] || return 1
	if command -v stat >/dev/null 2>&1; then
		_out=$(stat -L -c '%d:%i' "$_p" 2>/dev/null || true)
	fi
	if [ -z "$_out" ] && command -v lua >/dev/null 2>&1; then
		_out=$(_DD_ST_P="$_p" lua -e 'local ok,n=pcall(require,"nixio"); if ok and n then local s=n.fs.stat(os.getenv("_DD_ST_P") or ""); if s then print(tostring(s.dev)..":"..tostring(s.ino)) end end' 2>/dev/null || true)
	fi
	if [ -z "$_out" ] && command -v ucode >/dev/null 2>&1; then
		_out=$(ucode -e 'import { stat } from "fs"; let s = stat(ARGV[0]); if (s) printf("%d:%d\n", (s.dev.major * 256) + s.dev.minor, s.inode);' "$_p" 2>/dev/null || true)
	fi
	case "$_out" in
		[0-9]*:[0-9]*) printf '%s\n' "$_out"; return 0 ;;
	esac
	return 1
}

doanduy_uci_file_hash() {
	local _p="$1" _h=""
	[ -r "$_p" ] || return 1
	if command -v sha256sum >/dev/null 2>&1; then
		_h=$(sha256sum "$_p" 2>/dev/null | awk '{print $1}')
	elif command -v md5sum >/dev/null 2>&1; then
		_h=$(md5sum "$_p" 2>/dev/null | awk '{print $1}')
	elif command -v cksum >/dev/null 2>&1; then
		_h=$(cksum "$_p" 2>/dev/null | awk '{print $1 ":" $2}')
	fi
	[ -n "$_h" ] || return 1
	printf '%s\n' "$_h"
	return 0
}

_doanduy_inode_open_in_proc() {
	local _want="$1" _fd="" _st=""
	[ -n "$_want" ] && [ -d /proc ] || return 1
	for _fd in /proc/[0-9]*/fd/*; do
		[ -e "$_fd" ] || continue
		_st=$(doanduy_uci_stat_devino "$_fd" 2>/dev/null || true)
		[ "$_st" = "$_want" ] && return 0
	done
	return 1
}

# Scan BOTH raw confdir and canonical target dir for live libuci (.pkg.uci-*) or sibling (.pkg.ddtx.*) temps.
# No 5s shortcut: only proven stale when exclusive flock succeeds, no /proc/*/fd holds inode, and age > 30s.
doanduy_uci_has_live_libuci_tmp() {
	local _dir1="$1" _pkg="$2" _dir2="${3:-}" _d="" _f="" _now="" _mt="" _age=0 _st=""
	_now=$(date +%s 2>/dev/null || echo 0)
	for _d in "$_dir1" "$_dir2"; do
		[ -n "$_d" ] && [ -d "$_d" ] || continue
		[ "$_d" = "$_dir1" ] && [ -n "$_dir2" ] && [ "$_dir1" = "$_dir2" ] && _dir2=""
		for _f in "${_d}/.${_pkg}.uci-"* "${_d}/.${_pkg}.ddtx."*; do
			[ -e "$_f" ] || [ -L "$_f" ] || continue
			case "$_f" in
				*".ddtx.$$."*) continue ;;
			esac
			if command -v flock >/dev/null 2>&1; then
				if ! ( { command exec 4<"$_f"; } 2>/dev/null && flock -x -n 4 2>/dev/null ); then
					return 0
				fi
			fi
			_st=$(doanduy_uci_stat_devino "$_f" 2>/dev/null || true)
			if [ -n "$_st" ] && _doanduy_inode_open_in_proc "$_st"; then
				return 0
			fi
			if command -v stat >/dev/null 2>&1; then
				_mt=$(stat -c '%Y' "$_f" 2>/dev/null || echo 0)
			elif command -v lua >/dev/null 2>&1; then
				_mt=$(_DD_ST_P="$_f" lua -e 'local ok,n=pcall(require,"nixio"); if ok and n then local s=n.fs.lstat(os.getenv("_DD_ST_P") or ""); if s and s.mtime then print(tostring(s.mtime)) end end' 2>/dev/null || echo 0)
			elif command -v ucode >/dev/null 2>&1; then
				_mt=$(ucode -e 'import { lstat } from "fs"; let s = lstat(ARGV[0]); print(s ? s.mtime : 0);' "$_f" 2>/dev/null || echo 0)
			else
				_mt=0
			fi
			case "$_mt" in
				''|*[!0-9]*) return 0 ;;
			esac
			_age=$(( _now - _mt ))
			if [ "$_age" -le 30 ]; then
				return 0
			fi
		done
	done
	return 1
}

# Copy committed /etc/config/<pkg> directly from locked inode into dest_file under umask 077 (zero /tmp/.uci delta).
# Refuses symlink destination; writes atomically via temp file in same dir.
# Exit codes: 0 = ok, 2 = confirmed absent, 1 = error.
doanduy_uci_read_committed() {
	local _pkg="$1" _dest="$2"
	local _cfg_dir="${DOANDUY_UCI_CFG_DIR:-/etc/config}"
	local _lock_dir="${DOANDUY_UCI_LOCK_DIR:-/var/lock}"
	local _raw="${_cfg_dir}/${_pkg}"
	local _lock_file="${_lock_dir}/doanduy_uci_${_pkg}.lock"
	local _dest_dir=""
	doanduy_valid_pkg_name "$_pkg" || return 1
	[ -n "$_dest" ] && [ ! -L "$_dest" ] || return 1
	_dest_dir=$(dirname "$_dest")
	mkdir -p "$_lock_dir" "$_dest_dir" 2>/dev/null || return 1
	(
		umask 077
		if command -v flock >/dev/null 2>&1; then
			{ command exec 9>"$_lock_file"; } 2>/dev/null || exit 1
			doanduy_flock_wait_fd 9 x 50 || exit 1
		elif [ "${DOANDUY_NO_FLOCK_TEST:-0}" != "1" ]; then
			exit 1
		fi
		_cas=0
		while [ "$_cas" -lt 10 ]; do
			_cas=$((_cas + 1))
			if [ ! -e "$_raw" ] && [ ! -L "$_raw" ]; then
				exit 2
			fi
			_target=$(doanduy_uci_canon_target "$_raw") || exit 1
			[ -r "$_target" ] || exit 1
			_tdir=$(dirname "$_target")
			if doanduy_uci_has_live_libuci_tmp "$_cfg_dir" "$_pkg" "$_tdir"; then
				usleep 100000 2>/dev/null || sleep 1
				continue
			fi
			_rtmp=$(mktemp "${_dest_dir}/.dd_rc.$$.XXXXXX" 2>/dev/null || true)
			[ -n "$_rtmp" ] && [ -f "$_rtmp" ] || exit 1
			if command -v flock >/dev/null 2>&1; then
				if ! { command exec 5<"$_target"; } 2>/dev/null; then
					rm -f "$_rtmp" 2>/dev/null || true
					usleep 100000 2>/dev/null || sleep 1
					continue
				fi
				if ! doanduy_flock_wait_fd 5 s 20; then
					rm -f "$_rtmp" 2>/dev/null || true
					{ command exec 5<&-; } 2>/dev/null || true
					usleep 100000 2>/dev/null || sleep 1
					continue
				fi
				_fd_id=$(doanduy_uci_stat_devino /proc/self/fd/5) || { rm -f "$_rtmp"; { command exec 5<&-; } 2>/dev/null || true; usleep 100000 2>/dev/null || sleep 1; continue; }
				_tg_id=$(doanduy_uci_stat_devino "$_target") || { rm -f "$_rtmp"; { command exec 5<&-; } 2>/dev/null || true; usleep 100000 2>/dev/null || sleep 1; continue; }
				if [ "$_fd_id" != "$_tg_id" ]; then
					rm -f "$_rtmp" 2>/dev/null || true
					{ command exec 5<&-; } 2>/dev/null || true
					usleep 100000 2>/dev/null || sleep 1
					continue
				fi
				if doanduy_uci_has_live_libuci_tmp "$_cfg_dir" "$_pkg" "$_tdir"; then
					rm -f "$_rtmp" 2>/dev/null || true
					{ command exec 5<&-; } 2>/dev/null || true
					usleep 100000 2>/dev/null || sleep 1
					continue
				fi
				if ! cat <&5 > "$_rtmp" 2>/dev/null; then
					rm -f "$_rtmp" "$_dest" 2>/dev/null || true
					{ command exec 5<&-; } 2>/dev/null || true
					exit 1
				fi
				{ command exec 5<&-; } 2>/dev/null || true
			else
				if ! cat "$_target" > "$_rtmp" 2>/dev/null; then
					rm -f "$_rtmp" "$_dest" 2>/dev/null || true
					exit 1
				fi
			fi
			if [ -L "$_dest" ] || ! mv -f "$_rtmp" "$_dest" 2>/dev/null; then
				rm -f "$_rtmp" 2>/dev/null || true
				exit 1
			fi
			exit 0
		done
		exit 1
	)
}

_doanduy_uci_default_mode() {
	case "${1:-}" in
		wireless|camera|cctv_bot|doanduy_vault|doanduy_mesh|dropbear|doanduy_5g_stash) printf '600\n' ;;
		*) printf '644\n' ;;
	esac
}

_doanduy_uci_dir_trusted() {
	local _d="$1" _my_uid="" _cur="" _prev="" _du="" _dm="" _allow_sticky=0
	case "$_d" in /*) ;; *) return 1 ;; esac
	[ -d "$_d" ] && [ ! -L "$_d" ] || return 1
	_my_uid=$(id -u 2>/dev/null || echo 0)
	_cur="$_d"
	while [ -n "$_cur" ] && [ "$_cur" != "$_prev" ]; do
		[ -d "$_cur" ] && [ ! -L "$_cur" ] || return 1
		_du=""; _dm=""
		if command -v stat >/dev/null 2>&1; then
			_du=$(stat -c '%u' "$_cur" 2>/dev/null || true)
			_dm=$(stat -c '%a' "$_cur" 2>/dev/null || true)
		elif command -v ucode >/dev/null 2>&1; then
			_st_ua=$(ucode -e 'import { lstat } from "fs"; let s = lstat(ARGV[0]); if (s && s.type == "directory") printf("%d %o\n", s.uid, s.mode & 07777);' "$_cur" 2>/dev/null || true)
			_du="${_st_ua%% *}"
			_dm="${_st_ua#* }"
		elif command -v lua >/dev/null 2>&1; then
			_st_ua=$(_DD_ST_P="$_cur" lua -e 'local ok,n=pcall(require,"nixio"); if ok and n then local s=n.fs.lstat(os.getenv("_DD_ST_P") or ""); if s and s.type=="dir" and s.modestr then local function oct(t) local m=0; if t:sub(1,1)=="r" then m=m+4 end; if t:sub(2,2)=="w" then m=m+2 end; local x=t:sub(3,3); if x=="x" or x=="s" or x=="t" then m=m+1 end; return m end; local ms=s.modestr; local sp=0; if ms:sub(4,4)=="s" or ms:sub(4,4)=="S" then sp=sp+4 end; if ms:sub(7,7)=="s" or ms:sub(7,7)=="S" then sp=sp+2 end; if ms:sub(10,10)=="t" or ms:sub(10,10)=="T" then sp=sp+1 end; print(tostring(s.uid).." "..(sp>0 and tostring(sp) or "")..tostring(oct(ms:sub(2,4)))..tostring(oct(ms:sub(5,7)))..tostring(oct(ms:sub(8,10)))) end end' 2>/dev/null || true)
			_du="${_st_ua%% *}"
			_dm="${_st_ua#* }"
		else
			return 1
		fi
		case "$_du" in ''|*[!0-9]*) return 1 ;; esac
		case "$_dm" in ''|*[!0-7]*) return 1 ;; esac
		[ "$_du" = "0" ] || [ "$_du" = "$_my_uid" ] || return 1
		_allow_sticky=0
		[ "$_cur" != "$_d" ] && [ "$_du" = "0" ] && _allow_sticky=1
		printf '%s\n' "$_dm" | awk -v allow_sticky="$_allow_sticky" '
			{
				m = $1
				n = length(m)
				if (n < 3) exit 1
				s = (n >= 4) ? substr(m, n - 3, 1) + 0 : 0
				has_sticky = (s == 1 || s == 3 || s == 5 || s == 7)
				g = substr(m, n - 1, 1) + 0
				o = substr(m, n, 1) + 0
				if ((g == 2 || g == 3 || g == 6 || g == 7) || (o == 2 || o == 3 || o == 6 || o == 7)) {
					if (!(allow_sticky == 1 && has_sticky)) exit 1
				}
				exit 0
			}
		' || return 1
		[ "$_cur" = "/" ] && break
		_prev="$_cur"
		_cur=$(dirname "$_cur")
	done
	return 0
}

_doanduy_uci_has_shared_delta_overlap() {
	local _pkg="$1" _ops_file="$2" _ddir="${DOANDUY_UCI_DELTA_DIR:-/tmp/.uci}" _df=""
	_df="${_ddir}/${_pkg}"
	if [ ! -e "$_df" ] && [ ! -L "$_df" ]; then
		return 1
	fi
	[ -f "$_df" ] && [ ! -L "$_df" ] && [ -r "$_df" ] || return 0
	[ -s "$_df" ] || return 1
	_DD_PKG="$_pkg" _DD_OPS="$_ops_file" _DD_DELTA="$_df" awk '
		function add_target(path,    dot, s, o, rem) {
			if (path == "") return
			sub(/=.*/, "", path)
			if (substr(path, 1, plen + 1) == pkg ".") {
				rem = substr(path, plen + 2)
				if (index(rem, ".") > 0 || substr(rem, 1, 1) == "@") path = rem
			}
			dot = index(path, ".")
			if (dot > 0) {
				s = substr(path, 1, dot - 1)
				o = substr(path, dot + 1)
			} else {
				s = path
				o = ""
			}
			n_ops++
			op_sec[n_ops] = s
			op_opt[n_ops] = o
		}
		function add_rename_targets(spec,    eq, lhs, rhs, dot, sec) {
			if (spec == "") return
			if (substr(spec, 1, plen + 1) == pkg ".") {
				spec = substr(spec, plen + 2)
			}
			eq = index(spec, "=")
			if (eq == 0) {
				add_target(spec)
				return
			}
			lhs = substr(spec, 1, eq - 1)
			rhs = substr(spec, eq + 1)
			if (substr(rhs, 1, 1) == "\047" && substr(rhs, length(rhs), 1) == "\047" && length(rhs) >= 2) {
				rhs = substr(rhs, 2, length(rhs) - 2)
			} else if (substr(rhs, 1, 1) == "\"" && substr(rhs, length(rhs), 1) == "\"" && length(rhs) >= 2) {
				rhs = substr(rhs, 2, length(rhs) - 2)
			}
			add_target(lhs)
			if (rhs != "") {
				dot = index(lhs, ".")
				if (dot > 0) {
					sec = substr(lhs, 1, dot - 1)
					add_target(sec "." rhs)
				} else {
					add_target(rhs)
				}
			}
		}
		BEGIN {
			pkg = ENVIRON["_DD_PKG"]
			ops_file = ENVIRON["_DD_OPS"]
			delta_file = ENVIRON["_DD_DELTA"]
			n_ops = 0
			plen = length(pkg)
		}
		FILENAME == ops_file {
			line = $0
			gsub(/^[ \t]+|[ \t]+$/, "", line)
			if (line == "") next
			sp = index(line, " ")
			if (sp == 0) next
			op = substr(line, 1, sp - 1)
			rest = substr(line, sp + 1)
			if (op == "set" || op == "add_list" || op == "del_list") {
				add_target(rest)
			} else if (op == "delete") {
				add_target(rest)
			} else if (op == "add") {
				add_target("@" rest)
			} else if (op == "rename") {
				add_rename_targets(rest)
			} else if (op == "batch") {
				gsub(/^[ \t]+/, "", rest)
				sp2 = index(rest, " ")
				if (sp2 > 0) {
					bop = substr(rest, 1, sp2 - 1)
					brest = substr(rest, sp2 + 1)
					gsub(/^[ \t]+/, "", brest)
					if (bop == "add") {
						add_target("@" brest)
					} else if (bop == "rename") {
						add_rename_targets(brest)
					} else {
						if (substr(brest, 1, plen + 1) == pkg ".") brest = substr(brest, plen + 2)
						add_target(brest)
					}
				}
			}
			next
		}
		FILENAME == delta_file {
			line = $0
			gsub(/^[ \t]+|[ \t]+$/, "", line)
			if (line == "" || substr(line, 1, 1) == "#") next
			c1 = substr(line, 1, 1)
			is_rename = 0
			if (c1 == "+" || c1 == "-" || c1 == "~" || c1 == "|" || c1 == "@" || c1 == "^") {
				if (c1 == "@") is_rename = 1
				line = substr(line, 2)
			} else if (c1 !~ /^[A-Za-z0-9_]/) {
				found = 1
				exit 0
			}
			if (substr(line, 1, plen + 1) != pkg ".") next
			path = substr(line, plen + 2)
			eq = index(path, "=")
			rhs = ""
			if (eq > 0) {
				rhs = substr(path, eq + 1)
				if (substr(rhs, 1, 1) == "\047" && substr(rhs, length(rhs), 1) == "\047" && length(rhs) >= 2) {
					rhs = substr(rhs, 2, length(rhs) - 2)
				} else if (substr(rhs, 1, 1) == "\"" && substr(rhs, length(rhs), 1) == "\"" && length(rhs) >= 2) {
					rhs = substr(rhs, 2, length(rhs) - 2)
				}
				path = substr(path, 1, eq - 1)
			}
			dot = index(path, ".")
			if (dot > 0) {
				ds = substr(path, 1, dot - 1)
				do_opt = substr(path, dot + 1)
			} else {
				ds = path
				do_opt = ""
			}
			for (i = 1; i <= n_ops; i++) {
				os = op_sec[i]
				oo = op_opt[i]
				if (ds == os || substr(ds, 1, 1) == "@" || substr(os, 1, 1) == "@") {
					if (do_opt == "" || oo == "" || do_opt == oo) {
						found = 1
						exit 0
					}
				}
				if (is_rename && rhs != "") {
					if (do_opt == "") {
						if (rhs == os || substr(rhs, 1, 1) == "@") {
							found = 1
							exit 0
						}
					} else if (ds == os || substr(ds, 1, 1) == "@" || substr(os, 1, 1) == "@") {
						if (oo == "" || rhs == oo) {
							found = 1
							exit 0
						}
					}
				}
			}
		}
		END { exit(found ? 0 : 1) }
	' "$_ops_file" "$_df" 2>/dev/null
	case "$?" in
		0) return 0 ;;
		1) return 1 ;;
		*) return 0 ;;
	esac
}

_doanduy_uci_list_contains_exact() {
	local _show_out="$1" _want="$2"
	_DD_WANT="$_want" awk '
		BEGIN { found = 0; want = ENVIRON["_DD_WANT"] }
		{
			line = $0
			eq = index(line, "=")
			if (eq == 0) next
			s = substr(line, eq + 1)
			n = length(s)
			i = 1
			while (i <= n) {
				while (i <= n && substr(s, i, 1) ~ /[ \t]/) i++
				if (i > n) break
				ch = substr(s, i, 1)
				val = ""
				if (ch == "\047") {
					i++
					while (i <= n) {
						c = substr(s, i, 1)
						if (c == "\047") {
							if (substr(s, i + 1, 3) == "\\\047\047") {
								val = val "\047"
								i += 4
								continue
							}
							i++
							break
						}
						val = val c
						i++
					}
				} else {
					while (i <= n && substr(s, i, 1) !~ /[ \t]/) {
						val = val substr(s, i, 1)
						i++
					}
				}
				if (val == want) { found = 1; exit 0 }
			}
		}
		END { exit(found ? 0 : 1) }
	' <<EOF_LIST_CHK
$_show_out
EOF_LIST_CHK
}

# Atomically apply isolated UCI operations to committed /etc/config/<pkg> without committing unrelated /tmp/.uci/<pkg>.
# Usage: doanduy_uci_tx_commit <pkg> <ops_file> [preflight_fn]
# Ops lines: set <k=v> | add_list <k=v> | del_list <k=v> | delete <k> | add <type> | batch <uci batch line>
# Exit codes: 0 = published & synced, 1 = NOT published (untouched), 2 = pre-mv helper/IO error, 3 = published but dir fsync IO error, 4 = post-mv verify mismatch or retry failure after earlier mv.
doanduy_uci_tx_commit() {
	local _pkg="$1" _ops_file="$2" _preflight_fn="${3:-}"
	local _cfg_dir="${DOANDUY_UCI_CFG_DIR:-/etc/config}"
	local _lock_dir="${DOANDUY_UCI_LOCK_DIR:-/var/lock}"
	local _raw="${_cfg_dir}/${_pkg}"
	local _lock_file="${_lock_dir}/doanduy_uci_${_pkg}.lock"
	local _orig_pwd=""
	doanduy_valid_pkg_name "$_pkg" || return 1
	[ -r "$_ops_file" ] || return 1
	_orig_pwd=$(pwd 2>/dev/null || printf '/')
	case "$_ops_file" in /*) ;; *) _ops_file="${_orig_pwd}/${_ops_file}" ;; esac
	mkdir -p "$_lock_dir" 2>/dev/null || return 2
	if [ -d "$_cfg_dir" ] && command -v df >/dev/null 2>&1; then
		local _free_kb=""
		_free_kb=$(df -Pk "$_cfg_dir" 2>/dev/null | awk 'NR==2 {print $4}' | tr -cd '0-9')
		if [ -n "$_free_kb" ] && [ "$_free_kb" -lt 64 ] 2>/dev/null; then
			find "$_cfg_dir" -maxdepth 1 -type f \( -name '.doanduy_tx_tmp.*' -o -name '.*.ddtx.*' \) -mmin +2 -exec rm -f {} \; 2>/dev/null || true
			_free_kb=$(df -Pk "$_cfg_dir" 2>/dev/null | awk 'NR==2 {print $4}' | tr -cd '0-9')
			if [ -n "$_free_kb" ] && [ "$_free_kb" -lt 32 ] 2>/dev/null; then
				logger -t doanduy_uci_tx "Refusing commit for ${_pkg}: low space (${_free_kb}KB free) on ${_cfg_dir}" 2>/dev/null || true
				return 2
			fi
		fi
	fi
	(
		umask 077
		if command -v flock >/dev/null 2>&1; then
			{ command exec 9>"$_lock_file"; } 2>/dev/null || exit 2
			doanduy_flock_wait_fd 9 x 60 || exit 2
		elif [ "${DOANDUY_NO_FLOCK_TEST:-0}" != "1" ]; then
			exit 2
		fi
		_cas=0
		_had_verify_mismatch=0
		_ever_published=0
		_tx_exit_err() {
			[ "$_ever_published" = "1" ] && exit 4
			exit "${1:-1}"
		}
		while [ "$_cas" -lt 10 ]; do
			cd "$_orig_pwd" 2>/dev/null || true
			_cas=$((_cas + 1))
			_existed=1
			_was_symlink=0
			[ -L "$_raw" ] && _was_symlink=1
			if [ ! -e "$_raw" ] && [ ! -L "$_raw" ]; then
				if [ "${DOANDUY_UCI_ALLOW_CREATE:-0}" != "1" ]; then
					_tx_exit_err 1
				fi
				_existed=0
				_target="$_raw"
				mkdir -p "$_cfg_dir" 2>/dev/null || _tx_exit_err 2
			else
				_target=$(doanduy_uci_canon_target "$_raw") || _tx_exit_err 1
				[ -f "$_target" ] && [ -r "$_target" ] || _tx_exit_err 1
			fi
			_tdir=$(dirname "$_target")
			_tbase=$(basename "$_target")
			if [ "$_was_symlink" = "1" ] && ! _doanduy_uci_dir_trusted "$_tdir"; then
				_tx_exit_err 1
			fi
			_tdir_id=$(doanduy_uci_stat_devino "$_tdir" 2>/dev/null || true)
			[ -n "$_tdir_id" ] || _tx_exit_err 2
			if [ -z "$_preflight_fn" ] && _doanduy_uci_has_shared_delta_overlap "$_pkg" "$_ops_file"; then
				_tx_exit_err 1
			fi
			if doanduy_uci_has_live_libuci_tmp "$_cfg_dir" "$_pkg" "$_tdir"; then
				usleep 100000 2>/dev/null || sleep 1
				continue
			fi
			_fd_locked=0
			_fd_id=""
			if [ "$_existed" = "1" ] && command -v flock >/dev/null 2>&1; then
				if ! { command exec 5<"$_target"; } 2>/dev/null; then
					usleep 100000 2>/dev/null || sleep 1
					continue
				fi
				if ! doanduy_flock_wait_fd 5 x 20; then
					{ command exec 5<&-; } 2>/dev/null || true
					usleep 100000 2>/dev/null || sleep 1
					continue
				fi
				_fd_locked=1
				_fd_id=$(doanduy_uci_stat_devino /proc/self/fd/5) || { { command exec 5<&-; } 2>/dev/null || true; usleep 100000 2>/dev/null || sleep 1; continue; }
				_tg_id=$(doanduy_uci_stat_devino "$_target") || { { command exec 5<&-; } 2>/dev/null || true; usleep 100000 2>/dev/null || sleep 1; continue; }
				if [ "$_fd_id" != "$_tg_id" ]; then
					{ command exec 5<&-; } 2>/dev/null || true
					usleep 100000 2>/dev/null || sleep 1
					continue
				fi
				if doanduy_uci_has_live_libuci_tmp "$_cfg_dir" "$_pkg" "$_tdir"; then
					{ command exec 5<&-; } 2>/dev/null || true
					usleep 100000 2>/dev/null || sleep 1
					continue
				fi
			fi
			_tx=$(mktemp -d /tmp/dd_uci_tx.XXXXXX 2>/dev/null || true)
			if [ -z "$_tx" ] || [ ! -d "$_tx" ]; then
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				_tx_exit_err 2
			fi
			chmod 700 "$_tx" 2>/dev/null || { rm -rf "$_tx"; [ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true; _tx_exit_err 2; }
			_txp="__tx_${_pkg}_$$_${_cas}"
			if ! mkdir -p "$_tx/cfg" "$_tx/delta" 2>/dev/null; then
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				_tx_exit_err 2
			fi
			_omode=""
			if [ "$_existed" = "1" ]; then
				if [ "$_fd_locked" = "1" ] && [ -e /proc/self/fd/5 ]; then
					_omode=$(doanduy_uci_stat_mode /proc/self/fd/5 2>/dev/null || true)
				fi
				[ -n "$_omode" ] || _omode=$(doanduy_uci_stat_mode "$_target" 2>/dev/null || true)
				case "$_omode" in
					''|*[!0-7]*)
						rm -rf "$_tx"
						[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
						_tx_exit_err 2
						;;
				esac
				if [ "$_fd_locked" = "1" ]; then
					cat <&5 > "$_tx/pre" 2>/dev/null || { rm -rf "$_tx"; { command exec 5<&-; } 2>/dev/null || true; _tx_exit_err 2; }
				else
					cat "$_target" > "$_tx/pre" 2>/dev/null || { rm -rf "$_tx"; _tx_exit_err 2; }
				fi
				cp -p "$_tx/pre" "$_tx/cfg/${_txp}" 2>/dev/null || { rm -rf "$_tx"; [ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true; _tx_exit_err 2; }
				_pre_hash=$(doanduy_uci_file_hash "$_tx/pre") || { rm -rf "$_tx"; [ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true; usleep 100000 2>/dev/null || sleep 1; continue; }
			else
				_omode=$(_doanduy_uci_default_mode "$_pkg")
				: > "$_tx/cfg/${_txp}" || { rm -rf "$_tx"; _tx_exit_err 2; }
				_pre_hash="MISSING"
			fi
			if [ -n "$_preflight_fn" ]; then
				"$_preflight_fn" "$_tx/cfg" "$_txp" "$_tx/delta" "$_ops_file"
				_prc=$?
				if [ "$_prc" -ne 0 ]; then
					rm -rf "$_tx"
					[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
					_tx_exit_err "$_prc"
				fi
				if _doanduy_uci_has_shared_delta_overlap "$_pkg" "$_ops_file"; then
					rm -rf "$_tx"
					[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
					_tx_exit_err 1
				fi
			fi
			_op_fail=0
			while IFS= read -r _line || [ -n "$_line" ]; do
				[ -n "$_line" ] || continue
				case "$_line" in
					*' '*) _op="${_line%% *}"; _rest="${_line#* }" ;;
					*) _op_fail=1; break ;;
				esac
				case "$_op" in
					set)
						case "$_rest" in *=*) ;; *) _op_fail=1; break ;; esac
						_k="${_rest%%=*}"; _v="${_rest#*=}"
						case "$_k" in "${_pkg}."*) case "${_k#"${_pkg}".}" in *.*) _k="${_k#"${_pkg}".}" ;; esac ;; esac
						uci -c "$_tx/cfg" -t "$_tx/delta" -q set "${_txp}.${_k}=${_v}" || { _op_fail=1; break; }
						;;
					add_list)
						case "$_rest" in *=*) ;; *) _op_fail=1; break ;; esac
						_k="${_rest%%=*}"; _v="${_rest#*=}"
						case "$_k" in "${_pkg}."*) case "${_k#"${_pkg}".}" in *.*) _k="${_k#"${_pkg}".}" ;; esac ;; esac
						uci -c "$_tx/cfg" -t "$_tx/delta" -q add_list "${_txp}.${_k}=${_v}" || { _op_fail=1; break; }
						;;
					del_list)
						case "$_rest" in *=*) ;; *) _op_fail=1; break ;; esac
						_k="${_rest%%=*}"; _v="${_rest#*=}"
						case "$_k" in "${_pkg}."*) case "${_k#"${_pkg}".}" in *.*) _k="${_k#"${_pkg}".}" ;; esac ;; esac
						case "$_k" in
							''|.*|*.|*..*|*[' ''	']*) _op_fail=1; break ;;
							*.*) ;;
							*) _op_fail=1; break ;;
						esac
						uci -c "$_tx/cfg" -t "$_tx/delta" -q show "$_txp" >/dev/null 2>&1 || { _op_fail=1; break; }
						_dl_existed=0
						_dl_show=""
						if _dl_show=$(uci -c "$_tx/cfg" -t "$_tx/delta" -q show "${_txp}.${_k}" 2>/dev/null); then
							_dl_existed=1
						fi
						_dl_rc=0
						_dl_err=$(uci -c "$_tx/cfg" -t "$_tx/delta" del_list "${_txp}.${_k}=${_v}" 2>&1) || _dl_rc=$?
						if [ "$_dl_existed" -eq 1 ]; then
							if [ "$_dl_rc" -ne 0 ]; then
								if _doanduy_uci_list_contains_exact "$_dl_show" "$_v"; then
									_op_fail=1; break
								fi
								case "$_dl_err" in
									*"Entry not found"*) ;;
									*) _op_fail=1; break ;;
								esac
							fi
						elif [ "$_dl_rc" -ne 0 ]; then
							case "$_dl_err" in
								*"Entry not found"*) ;;
								*) _op_fail=1; break ;;
							esac
						fi
						if _dl_show_after=$(uci -c "$_tx/cfg" -t "$_tx/delta" -q show "${_txp}.${_k}" 2>/dev/null); then
							if _doanduy_uci_list_contains_exact "$_dl_show_after" "$_v"; then
								_op_fail=1; break
							fi
						else
							uci -c "$_tx/cfg" -t "$_tx/delta" -q show "$_txp" >/dev/null 2>&1 || { _op_fail=1; break; }
						fi
						;;
					delete)
						[ -n "$_rest" ] || { _op_fail=1; break; }
						case "$_rest" in "${_pkg}."*) case "${_rest#"${_pkg}".}" in *.*|@*) _rest="${_rest#"${_pkg}".}" ;; esac ;; esac
						case "$_rest" in
							''|.*|*.|*..*|*[' ''	']*) _op_fail=1; break ;;
						esac
						uci -c "$_tx/cfg" -t "$_tx/delta" -q show "$_txp" >/dev/null 2>&1 || { _op_fail=1; break; }
						_del_existed=0
						uci -c "$_tx/cfg" -t "$_tx/delta" -q show "${_txp}.${_rest}" >/dev/null 2>&1 && _del_existed=1
						if [ "$_del_existed" -eq 1 ]; then
							uci -c "$_tx/cfg" -t "$_tx/delta" -q delete "${_txp}.${_rest}" 2>/dev/null || { _op_fail=1; break; }
						else
							_del_err=""
							_del_err=$(uci -c "$_tx/cfg" -t "$_tx/delta" delete "${_txp}.${_rest}" 2>&1) || {
								case "$_del_err" in
									*"Entry not found"*) ;;
									*) _op_fail=1; break ;;
								esac
							}
						fi
						uci -c "$_tx/cfg" -t "$_tx/delta" -q show "$_txp" >/dev/null 2>&1 || { _op_fail=1; break; }
						if uci -c "$_tx/cfg" -t "$_tx/delta" -q show "${_txp}.${_rest}" >/dev/null 2>&1 || \
						   uci -c "$_tx/cfg" -t "$_tx/delta" -q get "${_txp}.${_rest}" >/dev/null 2>&1; then
							_op_fail=1; break
						fi
						;;
					add)
						[ -n "$_rest" ] || { _op_fail=1; break; }
						uci -c "$_tx/cfg" -t "$_tx/delta" -q add "${_txp}" "${_rest}" >/dev/null || { _op_fail=1; break; }
						;;
					batch)
						[ -n "$_rest" ] || { _op_fail=1; break; }
						_bl=$(printf '%s\n' "$_rest" | sed "s/ ${_pkg}\./ ${_txp}./g; s/^${_pkg}\./${_txp}./g")
						printf '%s\n' "$_bl" | uci -c "$_tx/cfg" -t "$_tx/delta" -q batch || { _op_fail=1; break; }
						;;
					*)
						# Unknown opcode MUST fail closed
						_op_fail=1
						break
						;;
				esac
			done < "$_ops_file"
			if [ "$_op_fail" -ne 0 ] || ! uci -c "$_tx/cfg" -t "$_tx/delta" -q commit "$_txp" 2>/dev/null; then
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				_tx_exit_err 1
			fi
			_staged_hash=$(doanduy_uci_file_hash "$_tx/cfg/${_txp}") || { rm -rf "$_tx"; [ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true; _tx_exit_err 2; }
			if ! cd "$_tdir" 2>/dev/null; then
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				_tx_exit_err 2
			fi
			_cwd_id=$(doanduy_uci_stat_devino "." 2>/dev/null || true)
			if [ -z "$_cwd_id" ] || [ "$_cwd_id" != "$_tdir_id" ]; then
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				_tx_exit_err 2
			fi
			_post_target=$(doanduy_uci_canon_target "$_raw" 2>/dev/null || true)
			if [ "$_existed" = "1" ]; then
				_post_hash=$(doanduy_uci_file_hash "./${_tbase}" 2>/dev/null || true)
				_post_tg_id=$(doanduy_uci_stat_devino "./${_tbase}" 2>/dev/null || true)
				if [ -z "$_post_hash" ] || [ -z "$_post_tg_id" ] || [ -L "./${_tbase}" ]; then
					rm -rf "$_tx"
					[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
					usleep 100000 2>/dev/null || sleep 1
					continue
				fi
			else
				_post_hash="MISSING"
				{ [ -e "./${_tbase}" ] || [ -L "./${_tbase}" ]; } && _post_hash="EXISTS_NOW"
				_post_tg_id=""
			fi
			if [ "$_post_target" != "$_target" ] || \
			   [ "$_post_hash" != "$_pre_hash" ] || \
			   { [ "$_fd_locked" = "1" ] && [ "$_fd_id" != "$_post_tg_id" ]; } || \
			   _doanduy_uci_has_shared_delta_overlap "$_pkg" "$_ops_file" || \
			   doanduy_uci_has_live_libuci_tmp "$_cfg_dir" "$_pkg" "."; then
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				usleep 100000 2>/dev/null || sleep 1
				continue
			fi
			_pub_name=".${_pkg}.ddtx.$$.${_cas}"
			_pub="./${_pub_name}"
			rm -f "$_pub" 2>/dev/null || true
			# Create inode with 0600 (umask 077 + noclobber) inside pinned CWD and copy/chmod via THAT SAME open FD 6!
			_pub_open_ok=0
			set -C
			if { command exec 6>"$_pub"; } 2>/dev/null; then
				_pub_open_ok=1
			fi
			set +C
			if [ "$_pub_open_ok" != "1" ]; then
				rm -f "$_pub" 2>/dev/null || true
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				_tx_exit_err 2
			fi
			if ! cat "$_tx/cfg/${_txp}" >&6 2>/dev/null; then
				{ command exec 6>&-; } 2>/dev/null || true
				rm -f "$_pub" 2>/dev/null || true
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				_tx_exit_err 2
			fi
			if [ -L "$_pub" ] || ! chmod "$_omode" "$_pub" 2>/dev/null; then
				{ command exec 6>&-; } 2>/dev/null || true
				rm -f "$_pub" 2>/dev/null || true
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				_tx_exit_err 2
			fi
			if [ -e /proc/self/fd/6 ]; then
				_pub_fd_id=$(doanduy_uci_stat_devino /proc/self/fd/6 2>/dev/null || true)
				_pub_path_id=$(doanduy_uci_stat_devino "$_pub" 2>/dev/null || true)
				_pub_mode=$(doanduy_uci_stat_mode /proc/self/fd/6 2>/dev/null || true)
				if [ -z "$_pub_fd_id" ] || [ "$_pub_fd_id" != "$_pub_path_id" ] || [ "$_pub_mode" != "$_omode" ]; then
					{ command exec 6>&-; } 2>/dev/null || true
					rm -f "$_pub" 2>/dev/null || true
					rm -rf "$_tx"
					[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
					_tx_exit_err 2
				fi
			else
				_pub_mode=$(doanduy_uci_stat_mode "$_pub" 2>/dev/null || true)
				if [ "$_pub_mode" != "$_omode" ]; then
					{ command exec 6>&-; } 2>/dev/null || true
					rm -f "$_pub" 2>/dev/null || true
					rm -rf "$_tx"
					[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
					_tx_exit_err 2
				fi
			fi
			{ command exec 6>&-; } 2>/dev/null || true
			if ! doanduy_fsync_path "$_pub"; then
				rm -f "$_pub" 2>/dev/null || true
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				_tx_exit_err 2
			fi
			_delta_file="${DOANDUY_UCI_DELTA_DIR:-/tmp/.uci}/${_pkg}"
			_df_locked=0
			if [ -f "$_delta_file" ] && [ ! -L "$_delta_file" ] && command -v flock >/dev/null 2>&1; then
				if ! { command exec 7<"$_delta_file"; } 2>/dev/null || ! doanduy_flock_wait_fd 7 x 5; then
					{ command exec 7<&-; } 2>/dev/null || true
					rm -f "$_pub" 2>/dev/null || true
					rm -rf "$_tx"
					[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
					usleep 100000 2>/dev/null || sleep 1
					continue
				fi
				_df_locked=1
			fi
			if _doanduy_uci_has_shared_delta_overlap "$_pkg" "$_ops_file"; then
				[ "$_df_locked" = "1" ] && { command exec 7<&-; } 2>/dev/null || true
				rm -f "$_pub" 2>/dev/null || true
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				_tx_exit_err 1
			fi
			_post_target2=$(doanduy_uci_canon_target "$_raw" 2>/dev/null || true)
			if [ "$_existed" = "1" ]; then
				_post_hash2=$(doanduy_uci_file_hash "./${_tbase}" 2>/dev/null || true)
				_post_tg_id2=$(doanduy_uci_stat_devino "./${_tbase}" 2>/dev/null || true)
			else
				_post_hash2="MISSING"
				{ [ -e "./${_tbase}" ] || [ -L "./${_tbase}" ]; } && _post_hash2="EXISTS_NOW"
				_post_tg_id2=""
			fi
			if [ "$_post_target2" != "$_target" ] || \
			   [ "$_post_hash2" != "$_pre_hash" ] || \
			   { [ "$_fd_locked" = "1" ] && [ "$_fd_id" != "$_post_tg_id2" ]; } || \
			   doanduy_uci_has_live_libuci_tmp "$_cfg_dir" "$_pkg" "."; then
				[ "$_df_locked" = "1" ] && { command exec 7<&-; } 2>/dev/null || true
				rm -f "$_pub" 2>/dev/null || true
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				usleep 100000 2>/dev/null || sleep 1
				continue
			fi
			_pub_id=$(doanduy_uci_stat_devino "$_pub" 2>/dev/null || true)
			_pub_lk_held=0
			if command -v flock >/dev/null 2>&1; then
				if ! { command exec 6<"$_pub"; } 2>/dev/null || ! flock -x -n 6 2>/dev/null; then
					{ command exec 6<&-; } 2>/dev/null || true
					[ "$_df_locked" = "1" ] && { command exec 7<&-; } 2>/dev/null || true
					rm -f "$_pub" 2>/dev/null || true
					rm -rf "$_tx"
					[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
					_tx_exit_err 2
				fi
				_pub_lk_held=1
			fi
			_cwd_now=$(doanduy_uci_stat_devino "." 2>/dev/null || true)
			if [ "$_cwd_now" != "$_tdir_id" ]; then
				[ "$_pub_lk_held" = "1" ] && { command exec 6<&-; } 2>/dev/null || true
				[ "$_df_locked" = "1" ] && { command exec 7<&-; } 2>/dev/null || true
				rm -f "$_pub" 2>/dev/null || true
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				_tx_exit_err 2
			fi
			if [ "$_existed" = "0" ]; then
				if ln "$_pub" "./${_tbase}" 2>/dev/null; then
					rm -f "$_pub" 2>/dev/null || true
				else
					[ "$_pub_lk_held" = "1" ] && { command exec 6<&-; } 2>/dev/null || true
					[ "$_df_locked" = "1" ] && { command exec 7<&-; } 2>/dev/null || true
					rm -f "$_pub" 2>/dev/null || true
					rm -rf "$_tx"
					[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
					_tx_exit_err 2
				fi
			elif ! mv -f "$_pub" "./${_tbase}" 2>/dev/null; then
				[ "$_pub_lk_held" = "1" ] && { command exec 6<&-; } 2>/dev/null || true
				[ "$_df_locked" = "1" ] && { command exec 7<&-; } 2>/dev/null || true
				rm -f "$_pub" 2>/dev/null || true
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				_tx_exit_err 2
			fi
			if _doanduy_uci_has_shared_delta_overlap "$_pkg" "$_ops_file"; then
				[ "$_pub_lk_held" = "1" ] && { command exec 6<&-; } 2>/dev/null || true
				[ "$_df_locked" = "1" ] && { command exec 7<&-; } 2>/dev/null || true
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				exit 4
			fi
			_ever_published=1
			# Post-publish verification while still holding FD 6, FD 7, FD 5 & FD 9!
			_live_id=$(doanduy_uci_stat_devino "./${_tbase}" 2>/dev/null || true)
			_live_hash=$(doanduy_uci_file_hash "./${_tbase}" 2>/dev/null || true)
			if [ -z "$_live_id" ] || [ "$_live_id" != "$_pub_id" ] || [ -z "$_live_hash" ] || [ "$_live_hash" != "$_staged_hash" ]; then
				[ "$_pub_lk_held" = "1" ] && { command exec 6<&-; } 2>/dev/null || true
				[ "$_df_locked" = "1" ] && { command exec 7<&-; } 2>/dev/null || true
				rm -rf "$_tx"
				[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
				exit 4
			fi
			doanduy_fsync_path "."
			_drc=$?
			[ "$_pub_lk_held" = "1" ] && { command exec 6<&-; } 2>/dev/null || true
			[ "$_df_locked" = "1" ] && { command exec 7<&-; } 2>/dev/null || true
			rm -rf "$_tx"
			[ "$_fd_locked" = "1" ] && { command exec 5<&-; } 2>/dev/null || true
			if [ "$_drc" -ne 0 ] && [ "$_drc" -ne 2 ]; then
				# Distinct code 3: file IS published on disk, dir fsync failed (real I/O error).
				exit 3
			fi
			exit 0
		done
		{ [ "$_had_verify_mismatch" = "1" ] || [ "$_ever_published" = "1" ]; } && exit 4
		exit 1
	)
}

# Serialized crontab writer under /var/lock/doanduy_crontab.lock
# Usage: doanduy_crontab_update <marker> <add|remove> [cron_line]
# Exit codes: 0 = ok & cron applied, 1 = failed, 3 = file published but dir fsync IO error.
doanduy_crontab_update() {
	local _marker="$1" _action="$2" _line="${3:-}"
	local _cron_file="${DOANDUY_CRONTAB_FILE:-/etc/crontabs/root}"
	local _lock_dir="${DOANDUY_UCI_LOCK_DIR:-/var/lock}"
	local _run_dir="${DOANDUY_RUN_DIR:-/var/run/doanduy}"
	local _cron_dir="" _stamp_file=""
	[ -n "$_marker" ] && [ -n "$_action" ] || return 1
	_cron_dir=$(dirname "$_cron_file")
	mkdir -p "$_cron_dir" "$_lock_dir" "$_run_dir" 2>/dev/null || return 1
	chmod 700 "$_run_dir" 2>/dev/null || true
	_stamp_file="${_run_dir}/cron_applied.hash"
	(
		umask 077
		if command -v flock >/dev/null 2>&1; then
			{ command exec 9>"${_lock_dir}/doanduy_crontab.lock"; } 2>/dev/null || exit 1
			doanduy_flock_wait_fd 9 x 60 || exit 1
		elif [ "${DOANDUY_NO_FLOCK_TEST:-0}" != "1" ]; then
			exit 1
		fi
		_tmp=$(mktemp "${_cron_dir}/.root.dd.XXXXXX" 2>/dev/null || true)
		[ -n "$_tmp" ] && [ -f "$_tmp" ] || exit 1
		if [ -L "$_cron_file" ]; then
			rm -f "$_tmp" 2>/dev/null || true
			exit 1
		fi
		if [ -e "$_cron_file" ]; then
			[ -f "$_cron_file" ] && [ -r "$_cron_file" ] || { rm -f "$_tmp" 2>/dev/null || true; exit 1; }
			_grc=0
			grep -Fv -e "$_marker" "$_cron_file" > "$_tmp" 2>/dev/null || _grc=$?
			if [ "$_grc" -eq 1 ]; then
				: > "$_tmp" 2>/dev/null || { rm -f "$_tmp" 2>/dev/null || true; exit 1; }
			elif [ "$_grc" -ne 0 ]; then
				rm -f "$_tmp" 2>/dev/null || true
				exit 1
			fi
		else
			: > "$_tmp" 2>/dev/null || { rm -f "$_tmp" 2>/dev/null || true; exit 1; }
		fi
		if [ "$_action" = "add" ]; then
			[ -n "$_line" ] || { rm -f "$_tmp"; exit 1; }
			printf '%s\n' "$_line" >> "$_tmp" || { rm -f "$_tmp"; exit 1; }
		elif [ "$_action" != "remove" ]; then
			rm -f "$_tmp"
			exit 1
		fi
		chmod 600 "$_tmp" 2>/dev/null || { rm -f "$_tmp"; exit 1; }
		_want_hash=$(doanduy_uci_file_hash "$_tmp") || { rm -f "$_tmp"; exit 1; }
		_pub_drc=0
		if [ -f "$_cron_file" ] && cmp -s "$_cron_file" "$_tmp" 2>/dev/null; then
			rm -f "$_tmp" 2>/dev/null || true
			chmod 600 "$_cron_file" 2>/dev/null || true
			_applied_hash=$(cat "$_stamp_file" 2>/dev/null || true)
			if [ "$_applied_hash" = "$_want_hash" ] && [ -z "${DOANDUY_SKIP_CRON_RELOAD:-}" ] && pidof crond >/dev/null 2>&1; then
				exit 0
			fi
			if [ "$_applied_hash" != "$_want_hash" ]; then
				doanduy_fsync_path "$_cron_dir" 2>/dev/null
				_pub_drc=$?
			fi
		else
			doanduy_fsync_path "$_tmp" || { rm -f "$_tmp"; exit 1; }
			mv -f "$_tmp" "$_cron_file" 2>/dev/null || { rm -f "$_tmp"; exit 1; }
			doanduy_fsync_path "$_cron_dir" 2>/dev/null
			_pub_drc=$?
			# Clear applied stamp until cron service confirms reload/restart AND dir fsync succeeded!
			rm -f "$_stamp_file" 2>/dev/null || true
		fi
		_cron_reloaded=0
		_cron_init="${DOANDUY_CRON_INIT:-/etc/init.d/cron}"
		if [ -x "$_cron_init" ] && [ -z "${DOANDUY_SKIP_CRON_RELOAD:-}" ]; then
			if ! ( { command exec 9>&-; } 2>/dev/null || true; "$_cron_init" reload >/dev/null 2>&1 || "$_cron_init" restart >/dev/null 2>&1 ); then
				rm -f "$_stamp_file" 2>/dev/null || true
				exit 1
			fi
			_cron_reloaded=1
		fi
		if [ "$_pub_drc" -ne 0 ] && [ "$_pub_drc" -ne 2 ]; then
			rm -f "$_stamp_file" 2>/dev/null || true
			exit 3
		fi
		if [ "$_cron_reloaded" = "1" ]; then
			printf '%s\n' "$_want_hash" > "$_stamp_file" 2>/dev/null || true
			exit 0
		fi
		rm -f "$_stamp_file" 2>/dev/null || true
		exit 2
	)
}

# Admission gate for doanduy RPCD scripts during deferred rpcd refresh.
# Pure live-lock protocol (ZERO sticky /tmp marker that can brick RPCs on SIGKILL or unprivileged DoS!).
# Refresher acquires exclusive LOCK_EX on /var/lock/dd_rpcd_inflight.lock; calls acquire non-blocking LOCK_SH.
# Usage: doanduy_rpcd_gate_enter [fd_num] (default fd=8)
# Returns 0 when admitted (holding shared flock on fd); returns 2 when refresh is draining or lock unavailable (fail-closed).
doanduy_rpcd_gate_enter() {
	local _fd="${1:-8}"
	local _lock_dir="${DOANDUY_UCI_LOCK_DIR:-/var/lock}"
	local _lock_file="${_lock_dir}/dd_rpcd_inflight.lock"
	case "$_fd" in
		[3-9]) ;;
		*) return 2 ;;
	esac
	mkdir -p "$_lock_dir" 2>/dev/null || return 2
	if ! command -v flock >/dev/null 2>&1; then
		[ "${DOANDUY_NO_FLOCK_TEST:-0}" = "1" ] && return 0
		return 2
	fi
	if ! eval "{ command exec ${_fd}>\"\$_lock_file\"; } 2>/dev/null"; then
		return 2
	fi
	if ! flock -s -n "$_fd" 2>/dev/null; then
		eval "{ command exec ${_fd}>&-; } 2>/dev/null || true"
		return 2
	fi
	return 0
}

# Convenience transactional helper for short op lists ("set <k=v>" / "delete <k>") with mock-uci test fallback.
doanduy_uci_tx_ops_argv() {
	local _pkg="$1"; shift
	[ "$#" -gt 0 ] || return 0
	local _is_mock=0 _op="" _ops_f="" _rc=0
	case "$(LC_ALL=C type uci 2>/dev/null || true)" in
		*function*) _is_mock=1 ;;
	esac
	if [ "$_is_mock" = "0" ] && [ -f "${DOANDUY_UCI_CFG_DIR:-/etc/config}/${_pkg}" ]; then
		_ops_f=$(mktemp "/tmp/dd_uci_ops.${_pkg}.XXXXXX" 2>/dev/null || true)
		if [ -n "$_ops_f" ] && [ -f "$_ops_f" ]; then
			: > "$_ops_f"
			for _op in "$@"; do
				printf '%s\n' "$_op" >> "$_ops_f"
			done
			doanduy_uci_tx_commit "$_pkg" "$_ops_f"
			_rc=$?
			rm -f "$_ops_f" 2>/dev/null || true
			[ "$_rc" -eq 0 ] || [ "$_rc" -eq 3 ] && return 0
			return 1
		fi
	fi
	for _op in "$@"; do
		case "$_op" in
			set\ *) uci -q set "${_pkg}.${_op#set }" 2>/dev/null || return 1 ;;
			delete\ *) uci -q delete "${_pkg}.${_op#delete }" 2>/dev/null || true ;;
		esac
	done
	uci commit "$_pkg" 2>/dev/null || return 1
}

# Arbitration helper: returns 0 when fw4 flow_offloading MUST stay disabled
# (active custom TTL rules OR active transparent/TProxy VPN such as PassWall/Nikki/HomeProxy).
doanduy_is_offload_blocked() {
	local _ttl_nft="${DOANDUY_CUSTOM_TTL_NFT:-/etc/nftables.d/10-custom-ttl.nft}"
	[ -f "$_ttl_nft" ] && return 0
	[ -f /etc/nftables.d/99-doanduy-custom-ttl.nft ] && return 0
	[ "$(uci -q get passwall2.@global[0].enabled 2>/dev/null)" = "1" ] && return 0
	[ "$(uci -q get passwall.@global[0].enabled 2>/dev/null)" = "1" ] && return 0
	[ "$(uci -q get nikki.config.enabled 2>/dev/null)" = "1" ] && return 0
	[ "$(uci -q get homeproxy.config.enabled 2>/dev/null)" = "1" ] && return 0
	if command -v nft >/dev/null 2>&1 && nft list tables 2>/dev/null | grep -qiE 'passwall|homeproxy|nikki|mihomo'; then
		return 0
	fi
	return 1
}

# Resolves the active primary dnsmasq conf-dir safely across custom UCI confdir & OpenWrt named instances.
doanduy_dnsmasq_resolve_confdir() {
	local _cd="" _sec="" _dis="" _port="" _f=""
	for _sec in $(uci -X -q show dhcp 2>/dev/null | sed -n 's/^dhcp\.\([^.=]*\)=dnsmasq$/\1/p'); do
		_dis=$(uci -q get "dhcp.${_sec}.disabled" 2>/dev/null || true)
		case "$_dis" in 1|on|true|yes|enabled) continue ;; esac
		_port=$(uci -q get "dhcp.${_sec}.port" 2>/dev/null | tr -d ' \r\n' || true)
		[ "$_port" = "0" ] && continue
		_cd=$(uci -q get "dhcp.${_sec}.confdir" 2>/dev/null | tr -d ' \r\n' || true)
		[ -n "$_cd" ] && { printf '%s\n' "$_cd"; return 0; }
		break
	done
	[ -n "$_cd" ] || _cd=$(uci -q get dhcp.@dnsmasq[0].confdir 2>/dev/null | tr -d ' \r\n' || true)
	if [ -z "$_cd" ]; then
		for _f in /var/etc/dnsmasq.conf.*; do
			[ -r "$_f" ] || continue
			_cd=$(sed -n 's/^conf-dir=//p' "$_f" 2>/dev/null | head -n 1)
			[ -n "$_cd" ] && break
		done
	fi
	if [ -z "$_cd" ]; then
		for _f in /tmp/dnsmasq.*.d /tmp/dnsmasq.d; do
			[ -d "$_f" ] && { _cd="$_f"; break; }
		done
	fi
	printf '%s\n' "${_cd:-/tmp/dnsmasq.d}"
}
