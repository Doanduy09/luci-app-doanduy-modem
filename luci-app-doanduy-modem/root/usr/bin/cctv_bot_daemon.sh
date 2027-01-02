#!/bin/sh
# DOANDUY CCTV Bot Dispatcher v8.5: Archive to Wired/Wi-Fi/ADB/Cloud NAS + 45MB Telegram Upload + Immediate Cache Cleanup
export PATH="${CCTV_PATH_PREFIX:+${CCTV_PATH_PREFIX}:}/usr/sbin:/usr/bin:/sbin:/bin"
export LANG="en_US.UTF-8"
export LC_ALL="en_US.UTF-8"
for _txl in "${DOANDUY_UCI_TX_LIB:-}" /usr/lib/doanduy_uci_tx.sh "$(dirname "$0")/../lib/doanduy_uci_tx.sh" "$(dirname "$0")/../../lib/doanduy_uci_tx.sh"; do
	[ -n "$_txl" ] && [ -r "$_txl" ] && { . "$_txl"; break; }
done
LOCK_DIR="${CCTV_LOCK_DIR:-/var/lock}"
if [ -n "${CCTV_MAX_CONCURRENT:-}" ]; then
	MAX_CONCURRENT_UPLOADS="$CCTV_MAX_CONCURRENT"
elif [ "$(awk '/^MemTotal:/ {print $2+0; exit}' /proc/meminfo 2>/dev/null || echo 2097152)" -lt 1258291 ]; then
	MAX_CONCURRENT_UPLOADS=1
else
	MAX_CONCURRENT_UPLOADS=2
fi
if [ -n "${CCTV_SLOT_WAIT:-}" ]; then
	SLOT_WAIT_SEC="$CCTV_SLOT_WAIT"
elif [ "$MAX_CONCURRENT_UPLOADS" -le 1 ]; then
	SLOT_WAIT_SEC=120
else
	SLOT_WAIT_SEC=30
fi
CURL_BIN="${CCTV_CURL_BIN:-curl}"
ADB_BIN="${CCTV_ADB_BIN:-adb}"

uci_q() {
	if [ -n "${CCTV_UCI_CONFDIR:-}" ]; then
		uci -c "$CCTV_UCI_CONFDIR" -q "$@"
	else
		uci -q "$@"
	fi
}

read_vault_kv_from_file() {
	local cf="$1" key="$2" raw="" val=""
	[ -f "$cf" ] || return 2
	raw=$(awk -v k="$key" 'BEGIN{FS="="} {k0=$1; gsub(/^[ \t]+|[ \t]+$/,"",k0); if(k0==k){found=1; v=substr($0,index($0,"=")+1); gsub(/\r/,"",v)}} END{if(!found) exit 2; printf "%s", v}' "$cf" 2>/dev/null)
	[ $? -eq 2 ] && return 2
	val="$raw"
	case "$val" in
		\'*\')
			val="${val#\'}"
			val="${val%\'}"
			val=$(printf '%s' "$val" | sed "s/'\\\\''/'/g")
			;;
		\"*\")
			val="${val#\"}"
			val="${val%\"}"
			val=$(printf '%s' "$val" | sed -e 's/\\"/"/g' -e 's/\\\$/$/g' -e 's/\\`/`/g' -e 's/\\\\/\\/g')
			;;
	esac
	printf '%s' "$val"
	[ -n "$val" ] && return 0
	return 3
}

# Only consult legacy flat files when canonical Vault has NEVER been migrated (prevents resurrecting deleted bots!)
is_vault_migrated() {
	[ -f "${CCTV_MULTI_FILE:-/etc/config/doanduy_vault_multi.json}" ] && return 0
	[ -f "${CCTV_VAULT_FILE:-/etc/config/doanduy_vault}" ] && return 0
	return 1
}

# Resolve canonical Vault master Telegram (token, chat_id) pair.
# Exit codes: 0 = authoritative non-empty pair printed; 2 = authoritative explicit empty pair (DO NOT fall back!); 1 = no authoritative Vault pair; 3 = read/parse error!
resolve_vault_master_tg_pair() {
	local mf="${CCTV_MULTI_FILE:-/etc/config/doanduy_vault_multi.json}" vf="${CCTV_VAULT_FILE:-/etc/config/doanduy_vault}"
	local out="" rc=1 t="" c="" trc=2 crc=2
	if [ -e "$mf" ] || [ -L "$mf" ]; then
		if [ ! -r "$mf" ] || ! command -v ucode >/dev/null 2>&1; then
			return 3
		fi
		out=$(ucode - "$mf" << 'UCODE_TG_MASTER' 2>/dev/null
import { readfile } from 'fs';
try {
	let raw = readfile(ARGV[0]);
	if (raw == null) exit(3);
	let d = json(raw);
	if (type(d) != 'object') exit(3);
	if (type(d.telegram_bots) == 'array') {
		if (length(d.telegram_bots) > 0) {
			let b = d.telegram_bots[0] || {};
			let t = trim('' + (b.token || ''));
			let c = trim('' + (b.chat_id || ''));
			if (t != '' && c != '') {
				printf('%s\t%s', t, c);
				exit(0);
			}
		}
		exit(2);
	}
	if (d.tg_bot_token != null || d.tg_admin_id != null) {
		let t = trim('' + (d.tg_bot_token || ''));
		let c = trim('' + (d.tg_admin_id || ''));
		if (t != '' && c != '') {
			printf('%s\t%s', t, c);
			exit(0);
		}
		exit(2);
	}
	exit(1);
} catch(e) { exit(3); }
UCODE_TG_MASTER
)
		rc=$?
		if [ "$rc" -eq 0 ] && [ -n "$out" ]; then
			printf '%s' "$out"
			return 0
		elif [ "$rc" -eq 2 ]; then
			return 2
		elif [ "$rc" -eq 3 ]; then
			return 3
		fi
	fi
	if [ -e "$vf" ] || [ -L "$vf" ]; then
		[ -r "$vf" ] || return 3
		t=$(read_vault_kv_from_file "$vf" TG_BOT_TOKEN); trc=$?
		c=$(read_vault_kv_from_file "$vf" TG_ADMIN_ID); crc=$?
		if [ "$trc" -eq 0 ] && [ "$crc" -eq 0 ] && [ -n "$t" ] && [ -n "$c" ]; then
			printf '%s\t%s' "$t" "$c"
			return 0
		fi
		if [ "$trc" -ne 2 ] || [ "$crc" -ne 2 ]; then
			return 2
		fi
	fi
	return 1
}

resolve_legacy_tg_pair() {
	local cf="" t="" c=""
	is_vault_migrated && return 1
	for cf in /etc/config/telegram_bot.conf /etc/config/router_secrets.conf /etc/config/personal_vault.conf; do
		[ -f "$cf" ] || continue
		t=$(read_vault_kv_from_file "$cf" TG_BOT_TOKEN || true)
		c=$(read_vault_kv_from_file "$cf" TG_ADMIN_ID || true)
		if [ -n "$t" ] && [ -n "$c" ]; then
			printf '%s\t%s' "$t" "$c"
			return 0
		fi
	done
	return 1
}

redact_nas_uri() {
	printf '%s' "$1" | sed -E 's#(://)[^/@?#]+@#\1***@#; s#[?#].*$##'
}

curl_cfg_escape() {
	printf '%s' "$1" | tr -d '\r\n' | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'
}

sync_path_strict() {
	local p="$1" _rc=1
	[ -n "$p" ] && [ -e "$p" ] && [ ! -L "$p" ] || return 1
	if command -v fsync >/dev/null 2>&1; then
		fsync "$p" >/dev/null 2>&1
		_rc=$?
		[ "$_rc" -eq 0 ] && return 0
	fi
	if type doanduy_fsync_path >/dev/null 2>&1; then
		doanduy_fsync_path "$p"
		return $?
	fi
	if command -v lua >/dev/null 2>&1 && printf 'require("nixio")\n' | lua - >/dev/null 2>&1; then
		lua - "$p" >/dev/null 2>&1 << 'EOF_SYNC'
local n = require("nixio")
local p = arg[1]
local lst = n.fs.lstat(p)
if not lst or lst.type == "lnk" then os.exit(1) end
local f = n.open(p, n.open_flags("rdonly"))
if not f then os.exit(1) end
local ok, serr = f:sync()
f:close()
if ok ~= nil and ok ~= false then os.exit(0) end
local en = tonumber(serr) or 0
local c = n.const or {}
if lst.type == "dir" and (en == (c.EINVAL or 22) or en == (c.ENOTSUP or 95) or en == (c.EOPNOTSUPP or 95) or en == 22 or en == 95 or en == 45) then
	os.exit(2)
end
os.exit(1)
EOF_SYNC
		return $?
	fi
	if command -v python3 >/dev/null 2>&1; then
		python3 -c 'import errno,os,sys
p=sys.argv[1]; is_dir=os.path.isdir(p)
fd=os.open(p, os.O_RDONLY | getattr(os,"O_NOFOLLOW",0))
try: os.fsync(fd); sys.exit(0)
except OSError as e:
    if is_dir and e.errno in (errno.EINVAL, errno.ENOTSUP, getattr(errno,"EOPNOTSUPP",errno.ENOTSUP)): sys.exit(2)
    sys.exit(1)
finally: os.close(fd)' "$p" >/dev/null 2>&1
		return $?
	fi
	# P1-16: NEVER silently fall back to BusyBox `sync` ignoring path arguments!
	return 1
}

# Pinned top-down directory ancestor fsync walk from stop_dir down to leaf_dir (never reopens pathnames along traversal!).
# Always invokes doanduy_fsync_dir_ancestors when available, and fails closed unless all synced dirs return 0!
sync_dir_ancestors_strict() {
	local leaf_dir="$1" stop_dir="${2:-/}" _rc=0
	[ -n "$leaf_dir" ] && [ -d "$leaf_dir" ] && [ ! -L "$leaf_dir" ] || return 1
	[ -n "$stop_dir" ] && [ -d "$stop_dir" ] && [ ! -L "$stop_dir" ] || return 1
	if command -v python3 >/dev/null 2>&1; then
		_DD_LEAF="$leaf_dir" _DD_STOP="$stop_dir" python3 -c '
import os, stat, sys, errno
leaf = os.path.normpath(os.environ["_DD_LEAF"])
stop = os.path.normpath(os.environ["_DD_STOP"])
dflags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_DIRECTORY", 0)
if stop == "/":
    rel = leaf.lstrip("/")
elif leaf == stop:
    rel = ""
elif leaf.startswith(stop + "/"):
    rel = leaf[len(stop) + 1:]
else:
    sys.exit(1)
segs = [s for s in rel.split("/") if s and s != "."]
if ".." in segs:
    sys.exit(1)
fds = []
try:
    sfd = os.open(stop, dflags)
    fds.append(sfd)
    cur = sfd
    for seg in segs:
        nfd = os.open(seg, dflags, dir_fd=cur)
        fds.append(nfd)
        cur = nfd
    lst = os.lstat(leaf)
    fst = os.fstat(fds[-1])
    if not stat.S_ISDIR(fst.st_mode) or fst.st_dev != lst.st_dev or fst.st_ino != lst.st_ino:
        sys.exit(1)
    for fd in reversed(fds):
        try:
            os.fsync(fd)
        except OSError as e:
            if e.errno in (errno.EINVAL, errno.ENOTSUP, getattr(errno, "EOPNOTSUPP", errno.ENOTSUP)):
                os.system("sync >/dev/null 2>&1")
                os.fsync(fd)
            else:
                raise
except Exception:
    sys.exit(1)
finally:
    for fd in fds:
        try:
            os.close(fd)
        except Exception:
            pass
sys.exit(0)
' 2>/dev/null
		return $?
	fi
	if command -v lua >/dev/null 2>&1 && printf 'require("nixio")\n' | lua - >/dev/null 2>&1; then
		_DD_LEAF="$leaf_dir" _DD_STOP="$stop_dir" lua -e '
			local n = require("nixio")
			local fs = n.fs
			local leaf = os.getenv("_DD_LEAF"):gsub("/+$", "")
			local stop = os.getenv("_DD_STOP"):gsub("/+$", "")
			if leaf == "" then leaf = "/" end
			if stop == "" then stop = "/" end
			local rel = ""
			if stop == "/" then
				rel = leaf:gsub("^/+", "")
			elseif leaf == stop then
				rel = ""
			elseif leaf:sub(1, #stop + 1) == stop .. "/" then
				rel = leaf:sub(#stop + 2)
			else
				os.exit(1)
			end
			local _cd = n.chdir or fs.chdir
			if not _cd then os.exit(1) end
			local lst = fs.lstat(leaf)
			local sst = fs.lstat(stop)
			if not lst or not sst or lst.type ~= "dir" or sst.type ~= "dir" then os.exit(1) end
			if not _cd(stop) then os.exit(1) end
			local fds = {}
			local function close_all()
				for i = #fds, 1, -1 do pcall(function() fds[i]:close() end) end
			end
			local sfd = n.open(".", n.open_flags("rdonly"))
			if not sfd then os.exit(1) end
			local sfst = sfd:stat()
			if not sfst or sfst.dev ~= sst.dev or sfst.ino ~= sst.ino then sfd:close(); os.exit(1) end
			fds[1] = sfd
			for seg in rel:gmatch("[^/]+") do
				if seg == ".." or seg == "." then close_all(); os.exit(1) end
				local pst = fs.lstat("./" .. seg)
				if not pst or pst.type ~= "dir" or not _cd("./" .. seg) then close_all(); os.exit(1) end
				local fd = n.open(".", n.open_flags("rdonly"))
				if not fd then close_all(); os.exit(1) end
				local fst = fd:stat()
				if not fst or fst.dev ~= pst.dev or fst.ino ~= pst.ino or fst.type ~= "dir" then
					fd:close(); close_all(); os.exit(1)
				end
				fds[#fds + 1] = fd
			end
			local lfst = fds[#fds]:stat()
			if not lfst or lfst.dev ~= lst.dev or lfst.ino ~= lst.ino then close_all(); os.exit(1) end
			for i = #fds, 1, -1 do
				local ok, serr = fds[i]:sync()
				if not ok then
					local en = tonumber(serr) or 0
					if en == 22 or en == 95 or en == 45 then
						os.execute("sync >/dev/null 2>&1")
						ok = fds[i]:sync()
					end
					if not ok then close_all(); os.exit(1) end
				end
			end
			close_all()
			os.exit(0)
		' 2>/dev/null
		return $?
	fi
	local _cur="$leaf_dir" _prev=""
	while [ -n "$_cur" ] && [ "$_cur" != "$_prev" ]; do
		sync_path_strict "$_cur"
		_rc=$?
		if [ "$_rc" -eq 2 ]; then
			command -v sync >/dev/null 2>&1 && sync 2>/dev/null || true
			sync_path_strict "$_cur"
			_rc=$?
		fi
		[ "$_rc" -eq 0 ] || return 1
		[ "$_cur" = "$stop_dir" ] && break
		[ "$_cur" = "/" ] && break
		_prev="$_cur"
		_cur=$(dirname "$_cur")
	done
	return 0
}

# Validate receipt cache root trust boundary (refuse symlinks; refuse group/world-writable non-/tmp cache roots)
# and ensure .cctv_receipts is a real non-symlink mode-0700 directory owned by current UID using pinned operations.
_mode_reject_gw_ww() {
	local m="$1" croot="$2"
	case "$m" in
		''|*[!0-7]*) return 1 ;;
	esac
	case "$m" in
		*[2367]|*[2367]?)
			# Allow sticky 1777 ONLY on system /tmp itself; refuse any group/world-writable non-/tmp cache root!
			[ "$croot" = "/tmp" ] && [ "$m" = "1777" ] && return 0
			return 1
			;;
	esac
	return 0
}

validate_receipt_paths() {
	local rdir="$1" cache_root="$2" _rname="" _prc=0 _cmode="" _rmode="" _ruid="" _cuid="" _myuid=""
	[ -n "$rdir" ] && [ -n "$cache_root" ] || return 1
	_rname=$(basename "$rdir")
	_receipt_op_pinned validate "$cache_root" "$_rname" "_" || _prc=$?
	if [ "$_prc" -eq 0 ]; then
		return 0
	elif [ "$_prc" -ne 42 ]; then
		return 1
	fi
	[ -d "$cache_root" ] && [ ! -L "$cache_root" ] || return 1
	_cmode=$(stat -c '%a' "$cache_root" 2>/dev/null || true)
	_mode_reject_gw_ww "$_cmode" "$cache_root" || return 1
	_myuid=$(id -u 2>/dev/null || echo 0)
	_cuid=$(stat -c '%u' "$cache_root" 2>/dev/null || true)
	[ -n "$_cuid" ] && { [ "$_cuid" = "$_myuid" ] || [ "$_cuid" = "0" ]; } || return 1
	(
		cd "$cache_root" 2>/dev/null || exit 1
		[ ! -L "./${_rname}" ] || exit 1
		if [ -e "./${_rname}" ] && [ ! -d "./${_rname}" ]; then
			exit 1
		fi
		if [ ! -d "./${_rname}" ]; then
			( umask 077; mkdir -m 700 "./${_rname}" 2>/dev/null ) || exit 1
		fi
		[ -d "./${_rname}" ] && [ ! -L "./${_rname}" ] || exit 1
		chmod 700 "./${_rname}" 2>/dev/null || exit 1
		_rmode=$(stat -c '%a' "./${_rname}" 2>/dev/null || true)
		[ "$_rmode" = "700" ] || exit 1
		_ruid=$(stat -c '%u' "./${_rname}" 2>/dev/null || true)
		[ -n "$_ruid" ] && [ "$_ruid" = "$_myuid" ] || exit 1
		exit 0
	)
}

# Pinned-dirfd / chdir-inode receipt publisher, verifier & unlinker (eliminates TOCTOU component swaps between validate, chmod, O_EXCL, fsync, rename, read & purge!)
_receipt_op_pinned() {
	local op="$1" cache_root="$2" rdir_name="$3" rcpt_name="$4" payload="${5:-}" extra1="${6:-}" extra2="${7:-}"
	[ -n "$cache_root" ] && [ -n "$rdir_name" ] && [ -n "$rcpt_name" ] || return 1
	case "$rdir_name" in */*|..|.) return 1 ;; esac
	if [ "$op" != "purge_ids" ]; then
		case "$rcpt_name" in */*|..|.) return 1 ;; esac
	fi
		_ensure_revoke_dir() {
			local _rd="$1" _existed=0 _rp=""
			[ -n "$_rd" ] && [ ! -L "$_rd" ] || return 1
			[ -d "$_rd" ] && _existed=1
			mkdir -p "$_rd" 2>/dev/null || return 1
			chmod 700 "$_rd" 2>/dev/null || true
			[ -d "$_rd" ] && [ ! -L "$_rd" ] || return 1
			if [ "$_existed" -eq 0 ]; then
				_rp=$(dirname "$_rd")
				sync_path_strict "$_rp" || return 1
			fi
			return 0
		}
		_revoke_dir_for_cache() {
			case "$cache_root" in
				/tmp/*|/var/run/*) printf '%s' "${DOANDUY_RUN_DIR:-/var/run/doanduy}/cctv_revoked_rcpt" ;;
				*) printf '%s' "${DOANDUY_PERSIST_REVOKE_DIR:-/etc/config/.cctv_revoked_rcpt}" ;;
			esac
		}
		_mark_revoked_rcpt() {
			local _rd="" _rk="" _rt="" _rc=1
			_rk=$(printf '%s|%s' "$rdir_name" "$rcpt_name" | sha256sum 2>/dev/null | awk '{print $1}')
			[ -n "$_rk" ] || return 1
			for _rd in "$(_revoke_dir_for_cache)" "${DOANDUY_RUN_DIR:-/var/run/doanduy}/cctv_revoked_rcpt"; do
				_ensure_revoke_dir "$_rd" || continue
				_rt="${_rd}/.${_rk}.tmp.$$"
				if (umask 077; : > "$_rt") 2>/dev/null && sync_path_strict "$_rt" && mv -f "$_rt" "${_rd}/${_rk}" 2>/dev/null && sync_path_strict "$_rd"; then
					_rc=0
				else
					rm -f "$_rt" 2>/dev/null || true
				fi
			done
			return "$_rc"
		}
		_rcpt_is_revoked() {
			local _rd="" _rk=""
			_rk=$(printf '%s|%s' "$rdir_name" "$rcpt_name" | sha256sum 2>/dev/null | awk '{print $1}')
			[ -n "$_rk" ] || return 1
			for _rd in "$(_revoke_dir_for_cache)" "${DOANDUY_RUN_DIR:-/var/run/doanduy}/cctv_revoked_rcpt"; do
				[ -e "${_rd}/${_rk}" ] && return 0
			done
			return 1
		}
		if [ "$op" = "check" ]; then
			_rcpt_is_revoked && return 1
		fi
		if command -v python3 >/dev/null 2>&1; then
			_DD_ROP="$op" _DD_CROOT="$cache_root" _DD_RNAME="$rdir_name" _DD_FNAME="$rcpt_name" _DD_BODY="$payload" _DD_EX1="$extra1" _DD_EX2="$extra2" python3 -c '
import os, stat, sys, errno
op = os.environ["_DD_ROP"]
croot = os.environ["_DD_CROOT"]
rname = os.environ["_DD_RNAME"]
fname = os.environ["_DD_FNAME"]
body = os.environ.get("_DD_BODY", "").encode("utf-8")
ex1 = os.environ.get("_DD_EX1", "")
ex2 = os.environ.get("_DD_EX2", "")
uid = os.geteuid()
dflags = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_DIRECTORY", 0)
cfd = os.open(croot, dflags)
try:
    cst = os.fstat(cfd)
    if not stat.S_ISDIR(cst.st_mode) or cst.st_uid not in (uid, 0):
        sys.exit(1)
    cmode = stat.S_IMODE(cst.st_mode)
    if (cmode & (stat.S_IWGRP | stat.S_IWOTH)):
        if not (croot == "/tmp" and cmode == 0o1777):
            sys.exit(1)
    if op in ("publish", "publish_durable", "validate"):
        try:
            os.mkdir(rname, 0o700, dir_fd=cfd)
        except OSError as e:
            if e.errno != errno.EEXIST:
                sys.exit(1)
    try:
        rfd = os.open(rname, dflags, dir_fd=cfd)
    except OSError as e:
        if op == "purge_ids" and e.errno == errno.ENOENT:
            sys.exit(0)
        sys.exit(1)
    try:
        rst = os.fstat(rfd)
        if not stat.S_ISDIR(rst.st_mode) or rst.st_uid != uid:
            sys.exit(1)
        os.fchmod(rfd, 0o700)
        if op == "validate":
            sys.exit(0)
        if op == "check":
            rff = os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0)
            try:
                ffd = os.open(fname, rff, dir_fd=rfd)
            except OSError:
                sys.exit(1)
            try:
                fst = os.fstat(ffd)
                if not stat.S_ISREG(fst.st_mode):
                    sys.exit(1)
                data = b""
                while len(data) < 65536:
                    c = os.read(ffd, 4096)
                    if not c:
                        break
                    data += c
            finally:
                os.close(ffd)
            if not data.endswith(b"\n"):
                sys.exit(1)
            lines = data.splitlines()
            sys.exit(0 if (b"done" in lines and b"ancestors_fsynced=1" in lines) else 1)
        if op == "purge_ids":
            ids = [x for x in fname.split(",") if x]
            targets = set()
            for ep in (ex1, ex2):
                if ep and os.path.basename(ep):
                    targets.add(os.path.basename(ep))
            try:
                entries = os.listdir(rfd)
            except Exception:
                entries = []
            for ent in entries:
                matched = ent in targets
                if not matched and ent.endswith(".done"):
                    for _id in ids:
                        if f"_{_id}_" in ent:
                            matched = True
                            break
                if matched:
                    try:
                        est = os.lstat(ent, dir_fd=rfd)
                        if not stat.S_ISDIR(est.st_mode):
                            os.unlink(ent, dir_fd=rfd)
                    except OSError as e:
                        if e.errno != errno.ENOENT:
                            sys.exit(1)
            try:
                os.fsync(rfd)
            except OSError as e:
                if e.errno not in (errno.EINVAL, errno.ENOTSUP, getattr(errno, "EOPNOTSUPP", errno.ENOTSUP)):
                    sys.exit(1)
            sys.exit(0)
        if op == "unlink":
            try:
                os.unlink(fname, dir_fd=rfd)
            except OSError as e:
                if e.errno != errno.ENOENT:
                    sys.exit(1)
            try:
                os.fsync(rfd)
            except OSError as e:
                if e.errno not in (errno.EINVAL, errno.ENOTSUP, getattr(errno, "EOPNOTSUPP", errno.ENOTSUP)):
                    sys.exit(1)
            sys.exit(0)
        def _fsync_dir_strict(fd):
            try:
                os.fsync(fd)
            except OSError as e:
                if e.errno in (errno.EINVAL, errno.ENOTSUP, getattr(errno, "EOPNOTSUPP", errno.ENOTSUP)):
                    os.system("sync >/dev/null 2>&1")
                    os.fsync(fd)
                else:
                    raise
        if op == "publish_durable":
            _fsync_dir_strict(cfd)
        try:
            os.lstat(fname, dir_fd=rfd)
            st_pre = os.lstat(fname, dir_fd=rfd)
            if stat.S_ISLNK(st_pre.st_mode) or stat.S_ISDIR(st_pre.st_mode):
                sys.exit(1)
        except OSError as e:
            if e.errno != errno.ENOENT:
                sys.exit(1)
        tname = f".{fname}.tmp.{os.getpid()}"
        try:
            os.unlink(tname, dir_fd=rfd)
        except OSError:
            pass
        full_body = (body + b"ancestors_fsynced=1\n") if op == "publish_durable" else body
        tflags = os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0)
        tfd = os.open(tname, tflags, 0o600, dir_fd=rfd)
        try:
            os.fchmod(tfd, 0o600)
            mv = memoryview(full_body)
            off = 0
            while off < len(mv):
                off += os.write(tfd, mv[off:])
            os.fsync(tfd)
        except OSError:
            try:
                os.unlink(tname, dir_fd=rfd)
            except OSError:
                pass
            sys.exit(1)
        finally:
            os.close(tfd)
        os.replace(tname, fname, src_dir_fd=rfd, dst_dir_fd=rfd)
        try:
            _fsync_dir_strict(rfd)
        except OSError:
            unlinked = False
            try:
                aff = os.O_RDWR | getattr(os, "O_NOFOLLOW", 0)
                afd = os.open(fname, aff, dir_fd=rfd)
                try:
                    os.ftruncate(afd, 0)
                    os.fsync(afd)
                finally:
                    os.close(afd)
            except OSError:
                pass
            try:
                os.unlink(fname, dir_fd=rfd)
                unlinked = True
            except OSError as ue:
                if ue.errno == errno.ENOENT:
                    unlinked = True
            if unlinked:
                rb_sync = False
                try:
                    _fsync_dir_strict(rfd)
                    rb_sync = True
                except OSError:
                    pass
                if rb_sync:
                    sys.exit(1)
            sys.exit(43)
    finally:
        os.close(rfd)
finally:
    os.close(cfd)
sys.exit(0)
' 2>/dev/null
		return $?
	fi
	if command -v lua >/dev/null 2>&1 && printf 'require("nixio")\n' | lua - >/dev/null 2>&1; then
		_DD_ROP="$op" _DD_CROOT="$cache_root" _DD_RNAME="$rdir_name" _DD_FNAME="$rcpt_name" _DD_BODY="$payload" _DD_EX1="$extra1" _DD_EX2="$extra2" lua -e '
			local n = require("nixio")
			local fs = n.fs
			local op = os.getenv("_DD_ROP")
			local croot = os.getenv("_DD_CROOT")
			local rname = os.getenv("_DD_RNAME")
			local fname = os.getenv("_DD_FNAME")
			local body = os.getenv("_DD_BODY") or ""
			local ex1 = os.getenv("_DD_EX1") or ""
			local ex2 = os.getenv("_DD_EX2") or ""
			local uid = n.getuid and n.getuid() or tonumber(io.popen("id -u"):read("*l")) or 0
			local cst = fs.lstat(croot)
			if not cst or cst.type ~= "dir" or (cst.uid ~= uid and cst.uid ~= 0) then os.exit(1) end
			local _cd = n.chdir or fs.chdir
			if not _cd or not _cd(croot) then os.exit(1) end
			local cfd = n.open(".", n.open_flags("rdonly"))
			if not cfd then os.exit(1) end
			local cfst = cfd:stat()
			if not cfst or cfst.dev ~= cst.dev or cfst.ino ~= cst.ino or cfst.type ~= "dir" then cfd:close(); os.exit(1) end
			local mod = tonumber(cfst.modedec or 0) or 0
			local g_dig = math.floor(mod / 10) % 10
			local o_dig = mod % 10
			if ((math.floor(g_dig / 2) % 2) == 1) or ((math.floor(o_dig / 2) % 2) == 1) then
				if not (croot == "/tmp" and mod == 1777) then cfd:close(); os.exit(1) end
			end
			if (op == "publish" or op == "publish_durable" or op == "validate") and not fs.lstat("./" .. rname) then
				fs.mkdir("./" .. rname, "0700")
			end
			local rst = fs.lstat("./" .. rname)
			if not rst then
				cfd:close()
				if op == "purge_ids" then os.exit(0) end
				os.exit(1)
			end
			if rst.type ~= "dir" or rst.uid ~= uid then cfd:close(); os.exit(1) end
			if not _cd("./" .. rname) then cfd:close(); os.exit(1) end
			local rfd = n.open(".", n.open_flags("rdonly"))
			if not rfd then cfd:close(); os.exit(1) end
			local rfst = rfd:stat()
			if not rfst or rfst.dev ~= rst.dev or rfst.ino ~= rst.ino or rfst.type ~= "dir" or rfst.uid ~= uid then
				rfd:close(); cfd:close(); os.exit(1)
			end
			fs.chmod(".", "0700")
			if op == "validate" then
				rfd:close(); cfd:close(); os.exit(0)
			end
			if op == "check" then
				local fst = fs.lstat("./" .. fname)
				if not fst or fst.type ~= "reg" then rfd:close(); cfd:close(); os.exit(1) end
				local ok_nf, oflags = pcall(n.open_flags, "rdonly", "nofollow")
				if not ok_nf then oflags = n.open_flags("rdonly") end
				local ff = n.open("./" .. fname, oflags)
				if not ff then rfd:close(); cfd:close(); os.exit(1) end
				local ffst = ff:stat()
				if not ffst or ffst.type ~= "reg" or ffst.dev ~= fst.dev or ffst.ino ~= fst.ino then ff:close(); rfd:close(); cfd:close(); os.exit(1) end
				local data = ff:read(65536) or ""
				ff:close(); rfd:close(); cfd:close()
				if data:sub(-1) ~= "\n" then os.exit(1) end
				local has_done, has_sync = false, false
				for line in data:gmatch("[^\r\n]+") do
					if line == "done" then has_done = true end
					if line == "ancestors_fsynced=1" then has_sync = true end
				end
				os.exit((has_done and has_sync) and 0 or 1)
			end
			if op == "purge_ids" then
				local ids = {}
				for tok in fname:gmatch("[^,]+") do ids[#ids + 1] = tok end
				local ex_b1 = ex1:match("([^/]+)$")
				local ex_b2 = ex2:match("([^/]+)$")
				local it = fs.dir(".")
				local del_ok = true
				if it then
					for ent in it do
						if ent ~= "." and ent ~= ".." then
							local hit = (ent == ex_b1) or (ent == ex_b2)
							if not hit and ent:sub(-5) == ".done" then
								for _, idv in ipairs(ids) do
									if ent:find("_" .. idv .. "_", 1, true) then hit = true; break end
								end
							end
							if hit then
								local est = fs.lstat("./" .. ent)
								if est and est.type ~= "dir" then
									local uok = os.remove("./" .. ent)
									if not uok or fs.lstat("./" .. ent) then del_ok = false end
								end
							end
						end
					end
				end
				local dsok, dserr = rfd:sync()
				rfd:close(); cfd:close()
				if not del_ok then os.exit(1) end
				if not dsok then
					local en = tonumber(dserr) or 0
					if en ~= 22 and en ~= 95 and en ~= 45 then os.exit(1) end
				end
				os.exit(0)
			end
			if op == "unlink" then
				local est = fs.lstat("./" .. fname)
				if est then
					local uok = os.remove("./" .. fname)
					if not uok or fs.lstat("./" .. fname) then
						rfd:close(); cfd:close(); os.exit(1)
					end
				end
				local dsok, dserr = rfd:sync()
				rfd:close(); cfd:close()
				if not dsok then
					local en = tonumber(dserr) or 0
					if en ~= 22 and en ~= 95 and en ~= 45 then os.exit(1) end
				end
				os.exit(0)
			end
			local function sync_dir_pinned(dfd)
				local dsok, dserr = dfd:sync()
				if dsok then return true end
				local en = tonumber(dserr) or 0
				if en == 22 or en == 95 or en == 45 then
					os.execute("sync >/dev/null 2>&1")
					dsok = dfd:sync()
					return dsok and true or false
				end
				return false
			end
			if op == "publish_durable" and not sync_dir_pinned(cfd) then
				rfd:close(); cfd:close(); os.exit(1)
			end
			local fst = fs.lstat("./" .. fname)
			if fst and (fst.type == "lnk" or fst.type == "link" or fst.type == "dir") then rfd:close(); cfd:close(); os.exit(1) end
			local tname = "./." .. fname .. ".tmp." .. tostring(n.getpid and n.getpid() or 0)
			os.remove(tname)
			local f = n.open(tname, n.open_flags("wronly", "creat", "excl"), "0600")
			if not f then rfd:close(); cfd:close(); os.exit(1) end
			local full_body = (op == "publish_durable") and (body .. "ancestors_fsynced=0\n") or body
			local ok = true
			if f.writeall then
				ok = f:writeall(full_body) and true or false
			else
				local pos, total = 1, #full_body
				while pos <= total do
					local nw = f:write(full_body:sub(pos))
					if not nw or nw <= 0 then ok = false; break end
					pos = pos + nw
				end
			end
			local sok = ok and f:sync() or false
			f:close()
			if not sok then os.remove(tname); rfd:close(); cfd:close(); os.exit(1) end
			local _mv = fs.rename or fs.move or os.rename
			local rok = _mv(tname, "./" .. fname)
			if not rok then os.remove(tname); rfd:close(); cfd:close(); os.exit(1) end
			if not sync_dir_pinned(rfd) then
				local ok_tf, toflags = pcall(n.open_flags, "rdwr", "trunc", "nofollow")
				if not ok_tf then toflags = n.open_flags("rdwr", "trunc") end
				local tf = n.open("./" .. fname, toflags)
				if tf then pcall(function() tf:sync() end); tf:close() end
				local rm_ok = os.remove("./" .. fname)
				local gone = (not fs.lstat("./" .. fname))
				if rm_ok or gone then pcall(function() sync_dir_pinned(rfd) end) end
				rfd:close(); cfd:close()
				os.exit(gone and 1 or 43)
			end
			if op == "publish_durable" then
				local final_body = body .. "ancestors_fsynced=1\n"
				local tname2 = "./." .. fname .. ".fin." .. tostring(n.getpid and n.getpid() or 0)
				os.remove(tname2)
				local f2 = n.open(tname2, n.open_flags("wronly", "creat", "excl"), "0600")
				if not f2 then os.remove("./" .. fname); pcall(function() sync_dir_pinned(rfd) end); rfd:close(); cfd:close(); os.exit(1) end
				local ok2 = true
				if f2.writeall then
					ok2 = f2:writeall(final_body) and true or false
				else
					local pos, total = 1, #final_body
					while pos <= total do
						local nw = f2:write(final_body:sub(pos))
						if not nw or nw <= 0 then ok2 = false; break end
						pos = pos + nw
					end
				end
				local sok2 = ok2 and f2:sync() or false
				f2:close()
				if not sok2 or not _mv(tname2, "./" .. fname) then
					os.remove(tname2)
					os.remove("./" .. fname)
					pcall(function() sync_dir_pinned(rfd) end)
					rfd:close(); cfd:close()
					os.exit(1)
				end
				if not sync_dir_pinned(rfd) then
					local rm_ok = os.remove("./" .. fname)
					local gone = (not fs.lstat("./" .. fname))
					local rb_sync = false
					if rm_ok or gone then rb_sync = sync_dir_pinned(rfd) end
					rfd:close(); cfd:close()
					os.exit((gone and rb_sync) and 1 or 43)
				end
			end
			rfd:close(); cfd:close()
			os.exit(0)
		' 2>/dev/null
		return $?
	fi
	return 42
}

_write_excl_file_0600() {
	local dst="$1" payload="$2"
	[ -n "$dst" ] && [ ! -L "$dst" ] || return 1
	(
		umask 077
		set -C
		printf '%s' "$payload" > "$dst"
	) 2>/dev/null || { rm -f "$dst" 2>/dev/null || true; return 1; }
	sync_path_strict "$dst" || { rm -f "$dst" 2>/dev/null || true; return 1; }
	return 0
}

# Durably publish a delivery receipt via dirfd/cwd-pinned O_CREAT|O_EXCL temp file + fsync + atomic rename + full ancestor fsync,
# setting ancestors_fsynced=1 ONLY after ancestor fsync succeeds and revoking/unlinking receipt if final ancestor fsync fails (N19, Grok A3)!
publish_receipt_durable() {
	local rcpt="$1" cache_root="${2:-}" rdir="" rname="" fname="" rtmp="" _prc=0
	_clear_revoked_rcpt() {
		local _rd="" _rk="" _clr_rc=0
		_rk=$(printf '%s|%s' "$rname" "$fname" | sha256sum 2>/dev/null | awk '{print $1}')
		[ -n "$_rk" ] || return 1
		for _rd in "${DOANDUY_PERSIST_REVOKE_DIR:-/etc/config/.cctv_revoked_rcpt}" "${DOANDUY_RUN_DIR:-/var/run/doanduy}/cctv_revoked_rcpt"; do
			[ -e "${_rd}/${_rk}" ] || [ -L "${_rd}/${_rk}" ] || continue
			if ! rm -f "${_rd}/${_rk}" 2>/dev/null || ! sync_path_strict "$_rd"; then
				_clr_rc=1
			fi
		done
		return "$_clr_rc"
	}
	[ -n "$rcpt" ] || return 1
	rdir=$(dirname "$rcpt")
	[ -n "$cache_root" ] || cache_root=$(dirname "$rdir")
	rname=$(basename "$rdir")
	fname=$(basename "$rcpt")
	validate_receipt_paths "$rdir" "$cache_root" || return 1
	[ ! -L "$rcpt" ] && [ ! -d "$rcpt" ] || return 1
	_receipt_op_pinned publish_durable "$cache_root" "$rname" "$fname" "done
" || _prc=$?
	if [ "$_prc" -eq 0 ]; then
		_clear_revoked_rcpt || return 1
		return 0
	elif [ "$_prc" -eq 43 ]; then
		_rk=$(printf '%s|%s' "$rname" "$fname" | sha256sum 2>/dev/null | awk '{print $1}')
		if [ -n "$_rk" ]; then
			case "$cache_root" in
				/tmp/*|/var/run/*) _rdirs="${DOANDUY_RUN_DIR:-/var/run/doanduy}/cctv_revoked_rcpt" ;;
				*) _rdirs="${DOANDUY_PERSIST_REVOKE_DIR:-/etc/config/.cctv_revoked_rcpt} ${DOANDUY_RUN_DIR:-/var/run/doanduy}/cctv_revoked_rcpt" ;;
			esac
			local _rev_ok=0 _rd_existed=0 _rd_p=""
			for _rd in $_rdirs; do
				_rd_existed=0
				[ -d "$_rd" ] && _rd_existed=1
				if [ ! -L "$_rd" ] && mkdir -p "$_rd" 2>/dev/null && [ -d "$_rd" ] && [ ! -L "$_rd" ]; then
					chmod 700 "$_rd" 2>/dev/null || true
					_rt="${_rd}/.${_rk}.tmp.$$"
					if (umask 077; : > "$_rt") 2>/dev/null && sync_path_strict "$_rt" && mv -f "$_rt" "${_rd}/${_rk}" 2>/dev/null && sync_path_strict "$_rd"; then
						if [ "$_rd_existed" = "1" ] || { _rd_p=$(dirname "$_rd") && sync_path_strict "$_rd_p"; }; then
							_rev_ok=1
						fi
					else
						rm -f "$_rt" 2>/dev/null || true
					fi
				fi
			done
			if [ "$_rev_ok" != "1" ]; then
				logger -t cctv_bot "⚠️ Cảnh báo: không thể đồng bộ bền vững dấu thu hồi biên nhận (${rname}/${fname})!"
			fi
		fi
		return 1
	elif [ "$_prc" -ne 42 ]; then
		# Pinned publish_durable already performed all cleanup/unlink on the SAME pinned dirfd!
		return 1
	fi
	rtmp="${rcpt}.tmp.$$"
	rm -f "$rtmp" 2>/dev/null || true
	_write_excl_file_0600 "$rtmp" "done
ancestors_fsynced=0
" || return 1
	if [ -L "$rcpt" ] || ! mv -f "$rtmp" "$rcpt" 2>/dev/null; then
		rm -f "$rtmp" 2>/dev/null || true
		return 1
	fi
	if ! sync_dir_ancestors_strict "$rdir" "$cache_root"; then
		_receipt_op_pinned unlink "$cache_root" "$rname" "$fname" 2>/dev/null || true
		return 1
	fi
	if [ -L "$rcpt" ] || [ ! -f "$rcpt" ] || ! printf 'ancestors_fsynced=1\n' >> "$rcpt" 2>/dev/null || ! sync_path_strict "$rcpt"; then
		: > "$rcpt" 2>/dev/null || true
		sync_path_strict "$rcpt" 2>/dev/null || true
		_receipt_op_pinned unlink "$cache_root" "$rname" "$fname" 2>/dev/null || true
		return 1
	fi
	_clear_revoked_rcpt || return 1
	return 0
}

_resolve_rclone_bin_and_cfg() {
	local rc_bin="" rc_cfg="" _c=""
	for rc_bin in "$(command -v rclone 2>/dev/null)" /usr/bin/rclone /mnt/mmcblk0p27/rclone; do
		[ -n "$rc_bin" ] && [ -x "$rc_bin" ] && break
		rc_bin=""
	done
	RCLONE_RESOLVED_BIN="$rc_bin"
	if [ -n "${RCLONE_CONFIG:-}" ]; then
		rc_cfg="$RCLONE_CONFIG"
	elif [ -n "$rc_bin" ]; then
		rc_cfg=$(timeout -k 2 5 "$rc_bin" config file </dev/null 2>/dev/null | awk 'NR>1 && $0 !~ /^[[:space:]]*$/ {print; exit}')
	fi
	if [ -z "$rc_cfg" ]; then
		for _c in "${HOME:-/root}/.config/rclone/rclone.conf" /root/.config/rclone/rclone.conf /etc/rclone/rclone.conf; do
			[ -f "$_c" ] && { rc_cfg="$_c"; break; }
		done
	fi
	RCLONE_RESOLVED_CFG="$rc_cfg"
}

# P1-19: Fingerprint rclone using `rclone config dump` (with the EXACT same --config & env) + ALL sorted RCLONE_* env vars,
# recursively checking wrapper types (alias, crypt, union, chunker, compress, hasher, cache, combine) and failing closed on dump error or unresolved wrapper!
compute_rclone_remote_fp() {
	local nas_path="$1" root_remote="" rc_bin="" rc_cfg="" dump_json="" all_rc_env="" chain_sig="" rc_sha=""
	root_remote="${nas_path%%:*}"
	[ -n "$root_remote" ] || { printf 'UNRESOLVED'; return 1; }
	RCLONE_RESOLVED_BIN=""
	RCLONE_RESOLVED_CFG=""
	_resolve_rclone_bin_and_cfg
	rc_bin="$RCLONE_RESOLVED_BIN"
	rc_cfg="$RCLONE_RESOLVED_CFG"
	if [ -z "$rc_bin" ]; then
		printf 'UNRESOLVED'
		return 1
	fi
	if [ -n "$rc_cfg" ]; then
		dump_json=$(timeout -k 2 10 "$rc_bin" --config "$rc_cfg" config dump </dev/null 2>/dev/null) || { printf 'UNRESOLVED'; return 1; }
	else
		dump_json=$(timeout -k 2 10 "$rc_bin" config dump </dev/null 2>/dev/null) || { printf 'UNRESOLVED'; return 1; }
	fi
	[ -n "$dump_json" ] || { printf 'UNRESOLVED'; return 1; }
	all_rc_env=$(env 2>/dev/null | grep '^RCLONE_' | LC_ALL=C sort || true)
	local _dump_tmp="" _env_tmp="" _old_um=""
	_old_um=$(umask)
	umask 077
	_dump_tmp=$(mktemp /tmp/.cctv_rc_dump.XXXXXX 2>/dev/null || true)
	_env_tmp=$(mktemp /tmp/.cctv_rc_env.XXXXXX 2>/dev/null || true)
	umask "$_old_um"
	if [ -z "$_dump_tmp" ] || [ -L "$_dump_tmp" ] || ! printf '%s' "$dump_json" > "$_dump_tmp" 2>/dev/null || \
	   [ -z "$_env_tmp" ] || [ -L "$_env_tmp" ] || ! printf '%s' "$all_rc_env" > "$_env_tmp" 2>/dev/null; then
		rm -f "$_dump_tmp" "$_env_tmp" 2>/dev/null || true
		printf 'UNRESOLVED'
		return 1
	fi
	if command -v ucode >/dev/null 2>&1; then
		chain_sig=$(ucode - "$root_remote" "$_env_tmp" "$_dump_tmp" << 'UCODE_RC_FP' 2>/dev/null
import { readfile } from 'fs';
try {
	let root = trim(ARGV[0] || '');
	let raw_env = readfile(ARGV[1] || '') || '';
	let dump_raw = readfile(ARGV[2] || '');
	if (dump_raw == null) exit(1);
	let dump = json(dump_raw);
	if (type(dump) != 'object' || root == '') exit(1);
	let env_map = {};
	let env_lines = split(raw_env, '\n');
	for (let i = 0; i < length(env_lines); i++) {
		let line = env_lines[i];
		if (!line) continue;
		let eq = index(line, '=');
		if (eq > 0) env_map[substr(line, 0, eq)] = substr(line, eq + 1);
	}
	function norm_key(s) {
		return replace(uc(s), /[^A-Z0-9]/g, '_');
	}
	function canon_val(v) {
		if (type(v) == 'object') {
			let ks = sort(keys(v));
			let parts = [];
			for (let i = 0; i < length(ks); i++) {
				push(parts, sprintf('%J:%s', ks[i], canon_val(v[ks[i]])));
			}
			return '{' + join(',', parts) + '}';
		}
		if (type(v) == 'array') {
			let parts = [];
			for (let i = 0; i < length(v); i++) push(parts, canon_val(v[i]));
			return '[' + join(',', parts) + ']';
		}
		return sprintf('%J', v);
	}
	let queue = [root];
	let visited = {};
	let depth = 0;
	let resolved_parts = [];
	while (length(queue) > 0) {
		let cur = shift(queue);
		if (visited[cur]) exit(1);
		visited[cur] = true;
		depth++;
		if (depth > 16) exit(1);
		let st = dump[cur];
		let pref = 'RCLONE_CONFIG_' + norm_key(cur) + '_';
		let has_env = false;
		let ks = keys(env_map);
		for (let i = 0; i < length(ks); i++) {
			if (index(ks[i], pref) == 0) { has_env = true; break; }
		}
		if (type(st) != 'object' && !has_env) exit(1);
		let st_obj = (type(st) == 'object') ? st : {};
		let rtype = lc(trim('' + (env_map[pref + 'TYPE'] != null ? env_map[pref + 'TYPE'] : (st_obj.type || ''))));
		if (rtype == '') exit(1);
		push(resolved_parts, cur + ':' + rtype + ':' + canon_val(st_obj));
		let tpref = 'RCLONE_' + norm_key(rtype) + '_';
		if (rtype == 'alias' || rtype == 'crypt' || rtype == 'chunker' || rtype == 'compress' || rtype == 'hasher' || rtype == 'cache') {
			let rref = env_map[pref + 'REMOTE'];
			if (rref == null) rref = env_map[tpref + 'REMOTE'];
			if (rref == null) rref = st_obj.remote;
			rref = trim('' + (rref || ''));
			if (rref == '') exit(1);
			if (substr(rref, 0, 1) == '/' || substr(rref, 0, 2) == './' || substr(rref, 0, 3) == '../') {
				// local path target
			} else {
				let col = index(rref, ':');
				if (col == -1) {
					if (rtype != 'alias') exit(1);
				} else {
					let nxt = substr(rref, 0, col);
					if (nxt == '') exit(1);
					push(queue, nxt);
				}
			}
		} else if (rtype == 'union' || rtype == 'combine') {
			let ups = env_map[pref + 'UPSTREAMS'];
			if (ups == null) ups = env_map[tpref + 'UPSTREAMS'];
			if (ups == null) ups = st_obj.upstreams;
			ups = trim('' + (ups || ''));
			if (ups == '') exit(1);
			let toks = split(ups, /[ \t]+/);
			for (let j = 0; j < length(toks); j++) {
				let tok = toks[j];
				if (!tok) continue;
				let eq = index(tok, '=');
				if (eq >= 0) tok = substr(tok, eq + 1);
				if (substr(tok, 0, 1) == '/' || substr(tok, 0, 2) == './' || substr(tok, 0, 3) == '../') continue;
				let col = index(tok, ':');
				if (col == 0) exit(1);
				if (col > 0) {
					let nxt = substr(tok, 0, col);
					if (nxt == '') exit(1);
					push(queue, nxt);
				}
			}
		}
	}
	printf('%s', join('\n', resolved_parts));
	exit(0);
} catch(e) { exit(1); }
UCODE_RC_FP
) || { rm -f "$_dump_tmp" "$_env_tmp" 2>/dev/null || true; printf 'UNRESOLVED'; return 1; }
	elif command -v python3 >/dev/null 2>&1; then
		chain_sig=$(python3 -c '
import json, re, sys
root = sys.argv[1].strip()
env_file = sys.argv[2]
dump_file = sys.argv[3]
try:
    with open(env_file, "r", encoding="utf-8") as efh:
        raw_env = efh.read()
    with open(dump_file, "r", encoding="utf-8") as fh:
        dump = json.load(fh)
except Exception:
    sys.exit(1)
if not isinstance(dump, dict) or not root:
    sys.exit(1)
env_map = {}
for line in raw_env.splitlines():
    if "=" in line:
        k, v = line.split("=", 1)
        env_map[k] = v
queue = [root]
visited = set()
parts = []
while queue:
    cur = queue.pop(0)
    if cur in visited or len(visited) >= 16:
        sys.exit(1)
    visited.add(cur)
    st = dump.get(cur)
    pref = "RCLONE_CONFIG_" + re.sub(r"[^A-Z0-9]", "_", cur.upper()) + "_"
    has_env = any(k.startswith(pref) for k in env_map)
    if not isinstance(st, dict) and not has_env:
        sys.exit(1)
    st_obj = st if isinstance(st, dict) else {}
    rtype = str(env_map.get(pref + "TYPE", st_obj.get("type", ""))).strip().lower()
    if not rtype:
        sys.exit(1)
    parts.append(f"{cur}:{rtype}:" + json.dumps(st_obj, sort_keys=True))
    tpref = "RCLONE_" + re.sub(r"[^A-Z0-9]", "_", rtype.upper()) + "_"
    if rtype in ("alias", "crypt", "chunker", "compress", "hasher", "cache"):
        rref = str(env_map.get(pref + "REMOTE", env_map.get(tpref + "REMOTE", st_obj.get("remote", "")))).strip()
        if not rref:
            sys.exit(1)
        if not (rref.startswith("/") or rref.startswith("./") or rref.startswith("../")):
            if ":" not in rref:
                if rtype != "alias":
                    sys.exit(1)
            else:
                nxt = rref.split(":", 1)[0]
                if not nxt:
                    sys.exit(1)
                queue.append(nxt)
    elif rtype in ("union", "combine"):
        ups = str(env_map.get(pref + "UPSTREAMS", env_map.get(tpref + "UPSTREAMS", st_obj.get("upstreams", "")))).strip()
        if not ups:
            sys.exit(1)
        for tok in ups.split():
            if "=" in tok:
                tok = tok.split("=", 1)[1]
            if tok.startswith("/") or tok.startswith("./") or tok.startswith("../"):
                continue
            if ":" in tok:
                nxt = tok.split(":", 1)[0]
                if not nxt:
                    sys.exit(1)
                queue.append(nxt)
print("\n".join(parts))
' "$root_remote" "$_env_tmp" "$_dump_tmp" 2>/dev/null) || { rm -f "$_dump_tmp" "$_env_tmp" 2>/dev/null || true; printf 'UNRESOLVED'; return 1; }
	else
		rm -f "$_dump_tmp" "$_env_tmp" 2>/dev/null || true
		printf 'UNRESOLVED'
		return 1
	fi
	rm -f "$_dump_tmp" "$_env_tmp" 2>/dev/null || true
	[ -n "$chain_sig" ] || { printf 'UNRESOLVED'; return 1; }
	rc_sha=$(printf '%s\n===CFG:%s===\n%s\n===ENV===\n%s\n' "$root_remote" "${rc_cfg:-none}" "$chain_sig" "$all_rc_env" | sha256sum 2>/dev/null | awk '{print $1}')
	if ! printf '%s' "$rc_sha" | grep -qE '^[0-9a-fA-F]{64}$'; then
		printf 'UNRESOLVED'
		return 1
	fi
	printf 'rclone|%s|%s' "$root_remote" "$rc_sha"
	return 0
}

is_mounted_mnt_path() {
	local p="$1" mnt_root=""
	case "$p" in
		*..*) return 1 ;;
	esac
	[ -n "${CCTV_ALLOW_UNMOUNTED_LOCAL:-}" ] && return 0
	case "$p" in
		/mnt/*)
			mnt_root=$(printf '%s' "$p" | awk -F/ '{print "/"$2"/"$3}')
			awk -v m="$mnt_root" '$2==m {found=1; exit} END{exit (found?0:1)}' /proc/mounts 2>/dev/null && return 0
			mountpoint -q "$mnt_root" 2>/dev/null && return 0
			return 1
			;;
		*)
			return 1
			;;
	esac
}

lookup_nas_auth() {
	local target_uri="$1" target_nas_id="${2:-}" mf="${CCTV_MULTI_FILE:-/etc/config/doanduy_vault_multi.json}"
	[ -f "$mf" ] || return 0
	command -v ucode >/dev/null 2>&1 || return 0
	ucode - "$mf" "$target_uri" "$target_nas_id" << 'UCODE_NAS_AUTH' 2>/dev/null || true
import { readfile } from 'fs';
try {
	let d = json(readfile(ARGV[0]) || '{}');
	let tgt = replace(ARGV[1] || '', /\/+$/, '');
	let want_id = trim(ARGV[2] || '');
	let arr = d.nas_targets || [];
	if (want_id != '') {
		// Camera is explicitly bound to a specific NAS row: ONLY use that row's auth (NEVER borrow credentials from another row sharing the URI!)
		for (let i = 0; i < length(arr); i++) {
			let n = arr[i] || {};
			if (trim(n.id || '') == want_id) {
				if ((n.auth || '') != '') printf('%s', n.auth);
				break;
			}
		}
	} else {
		// Legacy URI-only camera: match by normalized URI ONLY if unambiguous (1 matching row or identical auth across matches)
		let matches = [];
		for (let i = 0; i < length(arr); i++) {
			let n = arr[i] || {};
			if (replace(n.uri || '', /\/+$/, '') == tgt) push(matches, n.auth || '');
		}
		if (length(matches) == 1 && matches[0] != '') {
			printf('%s', matches[0]);
		} else if (length(matches) > 1 && matches[0] != '') {
			let same = true;
			for (let j = 1; j < length(matches); j++) {
				if (matches[j] != matches[0]) { same = false; break; }
			}
			if (same) printf('%s', matches[0]);
		}
	}
} catch(e) {}
UCODE_NAS_AUTH
}

# Single-pass UCI export parser for an already-loaded isolated committed package export (P1-15: zero per-option `uci get`, zero `/tmp/.uci` pollution!).
# Outputs TAB-delimited: sec_exists\tsec_type\tname\tnas_path\tnas_id\tpush_tg\tbot_token\tchat_id\tmac\tip\trtsp_url\tglob_push\tglob_tok\tglob_cid
_parse_uci_export_pkg_for_cam() {
	local exp_file="$1" cid="$2"
	[ -r "$exp_file" ] || return 1
	awk -v cid="$cid" '
		function unq(v) {
			sub(/^[ \t]+/, "", v); sub(/[ \t\r\n]+$/, "", v)
			if (length(v) >= 2 && substr(v, 1, 1) == "\x27" && substr(v, length(v), 1) == "\x27") {
				v = substr(v, 2, length(v) - 2)
				gsub(/\x27\\\x27\x27/, "\x27", v)
			} else if (length(v) >= 2 && substr(v, 1, 1) == "\"" && substr(v, length(v), 1) == "\"") {
				v = substr(v, 2, length(v) - 2)
			}
			gsub(/[\t\r\n]/, " ", v)
			return v
		}
		BEGIN {
			cur = ""; cur_t = ""
			sec_ex = 0; sec_t = ""
			o_name = ""; o_np = ""; o_ni = ""; o_ptg = ""; o_bt = ""; o_ci = ""; o_mac = ""; o_ip = ""; o_rtsp = ""
			g_ptg = ""; g_bt = ""; g_ci = ""
		}
		/^[ \t]*config[ \t]+/ {
			line = $0
			sub(/^[ \t]*config[ \t]+/, "", line)
			sub(/[ \t\r\n]+$/, "", line)
			sp = match(line, /[ \t]+/)
			if (sp > 0) {
				t = unq(substr(line, 1, sp - 1))
				n = unq(substr(line, sp + RLENGTH))
			} else {
				t = unq(line); n = ""
			}
			cur = n; cur_t = t
			if (n == cid) { sec_ex = 1; sec_t = t }
			next
		}
		/^[ \t]*option[ \t]+/ {
			if (cur != cid && cur != "global") next
			line = $0
			sub(/^[ \t]*option[ \t]+/, "", line)
			sp = match(line, /[ \t]+/)
			if (sp <= 1) next
			k = substr(line, 1, sp - 1)
			v = unq(substr(line, sp + RLENGTH))
			if (cur == cid) {
				if (k == "name") o_name = v
				else if (k == "nas_path") o_np = v
				else if (k == "nas_id") o_ni = v
				else if (k == "push_tg") o_ptg = v
				else if (k == "bot_token") o_bt = v
				else if (k == "chat_id") o_ci = v
				else if (k == "mac") o_mac = v
				else if (k == "ip") o_ip = v
				else if (k == "rtsp_url") o_rtsp = v
			} else if (cur == "global") {
				if (k == "push_to_telegram") g_ptg = v
				else if (k == "bot_token") g_bt = v
				else if (k == "chat_id") g_ci = v
			}
		}
		END {
			printf "%d\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n", \
				sec_ex, sec_t, o_name, o_np, o_ni, o_ptg, o_bt, o_ci, o_mac, o_ip, o_rtsp, g_ptg, g_bt, g_ci
		}
	' "$exp_file" 2>/dev/null
}

# Check whether cam_id is still configured in UCI (mock-UCI fallback ONLY when config files do not exist in test confdir!)
camera_configured_in_uci() {
	local cid="$1" t1="" t2="" _opt=""
	[ -n "$cid" ] || return 1
	case "$cid" in settings|global) return 1 ;; esac
	t1=$(uci_q get "camera.${cid}" || true)
	t2=$(uci_q get "cctv_bot.${cid}" || true)
	if [ "$t1" = "camera" ] || [ "$t2" = "cctv_camera" ]; then
		return 0
	fi
	if [ -n "$t1" ] || [ -n "$t2" ]; then
		return 1
	fi
	if [ -n "$(uci_q show "camera.${cid}" || true)" ] || [ -n "$(uci_q show "cctv_bot.${cid}" || true)" ]; then
		return 0
	fi
	for _opt in "camera.${cid}.ip" "camera.${cid}.rtsp_url" "camera.${cid}.name" "camera.${cid}.nas_path" "camera.${cid}.enabled" \
	            "cctv_bot.${cid}.name" "cctv_bot.${cid}.bot_token" "cctv_bot.${cid}.chat_id" "cctv_bot.${cid}.nas_path" "cctv_bot.${cid}.enabled"; do
		[ -n "$(uci_q get "$_opt" || true)" ] && return 0
	done
	return 1
}

# Resolve camera existence, identity (mac/ip/rtsp), NAS (id, uri, auth, fp), AND Telegram (push_tg, token, chat_id, unresolved)
# while caller ALREADY holds shared VAULT_LOCK (LOCK_SH on fd 6)!
_resolve_cam_dispatch_snapshot_locked() {
	local cam_id="$1"
	local vjournal="${CCTV_VAULT_COMMIT_JOURNAL:-${VAULT_COMMIT_JOURNAL:-/etc/config/.doanduy_vault_commit.json}}"
	local mf="${CCTV_MULTI_FILE:-/etc/config/doanduy_vault_multi.json}"
	local vf="${CCTV_VAULT_FILE:-/etc/config/doanduy_vault}"
	local uci_dir="${CCTV_UCI_CONFDIR:-/etc/config}"
	SNAP_STATUS="SNAPSHOT_ERR"
	SNAP_ERR_REASON="unknown"
	SNAP_CAM_SEC="$cam_id"
	SNAP_CAM_NAME="$cam_id"
	SNAP_NAS_STATUS="NONE"
	SNAP_NAS_ID=""
	SNAP_NAS_PATH=""
	SNAP_NAS_AUTH=""
	SNAP_NAS_FP="NONE"
	SNAP_PUSH_TG="1"
	SNAP_TG_TOKEN=""
	SNAP_TG_TOKEN_HASH="EMPTY"
	SNAP_TG_CHAT_ID=""
	SNAP_TG_UNRESOLVED="0"
	SNAP_CAM_MAC=""
	SNAP_CAM_MAC_LC=""
	SNAP_CAM_IP=""
	SNAP_CAM_RTSP=""
	SNAP_RTSP_HASH="EMPTY"

	local _snap_out="" _snap_rc=0
	_snap_out=$(
		# Refuse reading half-committed Vault/UCI state while a Vault commit journal is pending!
		if [ -e "$vjournal" ] || [ -L "$vjournal" ]; then
			printf 'SNAPSHOT_ERR\tpending_journal\n'
			exit 0
		fi
		if ! command -v uci >/dev/null 2>&1; then
			printf 'SNAPSHOT_ERR\tuci_missing\n'
			exit 0
		fi
		if [ -e "$mf" ] || [ -L "$mf" ]; then
			if [ ! -r "$mf" ] || ! command -v ucode >/dev/null 2>&1; then
				printf 'SNAPSHOT_ERR\tvault_multi_unreadable\n'
				exit 0
			fi
		fi
		if [ -e "$vf" ] || [ -L "$vf" ]; then
			if [ ! -r "$vf" ]; then
				printf 'SNAPSHOT_ERR\tvault_file_unreadable\n'
				exit 0
			fi
		fi

		case "$cam_id" in
			""|settings|global)
				printf 'DELETED\tinvalid_cam_id\n'
				exit 0
				;;
		esac

		# P1-15: Load committed /etc/config/camera and /etc/config/cctv_bot ONCE via doanduy_uci_read_committed into isolated temp __tx_* dir (ZERO /tmp/.uci delta pollution!)
		_cam_present=0; _bot_present=0; _use_mock_uci=0
		_snap_tmp=$(mktemp -d /tmp/dd_cctv_snap.XXXXXX 2>/dev/null || true)
		if [ -z "$_snap_tmp" ] || [ ! -d "$_snap_tmp" ]; then
			printf 'SNAPSHOT_ERR\tsnap_tmp_failed\n'
			exit 0
		fi
		mkdir -p "${_snap_tmp}/cfg" "${_snap_tmp}/delta" 2>/dev/null || { rm -rf "$_snap_tmp"; printf 'SNAPSHOT_ERR\tsnap_tmp_failed\n'; exit 0; }

		_rc_cam=0; _rc_bot=0
		if type doanduy_uci_read_committed >/dev/null 2>&1; then
			DOANDUY_UCI_LOCK_DIR="${DOANDUY_UCI_LOCK_DIR:-$LOCK_DIR}" DOANDUY_UCI_CFG_DIR="$uci_dir" doanduy_uci_read_committed camera "${_snap_tmp}/cfg/__tx_camera" || _rc_cam=$?
			DOANDUY_UCI_LOCK_DIR="${DOANDUY_UCI_LOCK_DIR:-$LOCK_DIR}" DOANDUY_UCI_CFG_DIR="$uci_dir" doanduy_uci_read_committed cctv_bot "${_snap_tmp}/cfg/__tx_cctv_bot" || _rc_bot=$?
		else
			_rc_cam=2; _rc_bot=2
			if [ -e "${uci_dir}/camera" ] || [ -L "${uci_dir}/camera" ]; then
				[ -r "${uci_dir}/camera" ] && cat "${uci_dir}/camera" > "${_snap_tmp}/cfg/__tx_camera" 2>/dev/null && _rc_cam=0 || _rc_cam=1
			fi
			if [ -e "${uci_dir}/cctv_bot" ] || [ -L "${uci_dir}/cctv_bot" ]; then
				[ -r "${uci_dir}/cctv_bot" ] && cat "${uci_dir}/cctv_bot" > "${_snap_tmp}/cfg/__tx_cctv_bot" 2>/dev/null && _rc_bot=0 || _rc_bot=1
			fi
		fi
		if [ "$_rc_cam" -eq 1 ]; then
			rm -rf "$_snap_tmp" 2>/dev/null || true
			printf 'SNAPSHOT_ERR\tuci_camera_read_error\n'
			exit 0
		fi
		if [ "$_rc_bot" -eq 1 ]; then
			rm -rf "$_snap_tmp" 2>/dev/null || true
			printf 'SNAPSHOT_ERR\tuci_bot_read_error\n'
			exit 0
		fi
		[ "$_rc_cam" -eq 0 ] && _cam_present=1
		[ "$_rc_bot" -eq 0 ] && _bot_present=1

		_c_ex=0; _c_type=""; _c_name=""; _c_path=""; _c_id=""; _c_mac=""; _c_ip=""; _c_rtsp=""
		_b_ex=0; _b_type=""; _b_name=""; _b_path=""; _b_id=""; _push_tg=""; _cam_tok=""; _cam_cid=""; _glob_ptg=""; _glob_tok=""; _glob_cid=""

		if [ "$_cam_present" = "0" ] && [ "$_bot_present" = "0" ] && [ -n "${CCTV_UCI_CONFDIR:-}" ]; then
			# Unit-test harness compatibility: mock `uci` script in PATH without backing files in CCTV_UCI_CONFDIR
			_use_mock_uci=1
		fi

		if [ "$_use_mock_uci" = "1" ]; then
			rm -rf "$_snap_tmp" 2>/dev/null || true
			if ! camera_configured_in_uci "$cam_id"; then
				printf 'DELETED\tnot_in_uci\n'
				exit 0
			fi
			_c_name=$(uci_q get "camera.${cam_id}.name" || true)
			_b_name=$(uci_q get "cctv_bot.${cam_id}.name" || true)
			_c_path=$(uci_q get "camera.${cam_id}.nas_path" || true)
			_c_id=$(uci_q get "camera.${cam_id}.nas_id" || true)
			_b_path=$(uci_q get "cctv_bot.${cam_id}.nas_path" || true)
			_b_id=$(uci_q get "cctv_bot.${cam_id}.nas_id" || true)
			_c_mac=$(uci_q get "camera.${cam_id}.mac" || true)
			_c_ip=$(uci_q get "camera.${cam_id}.ip" || true)
			_c_rtsp=$(uci_q get "camera.${cam_id}.rtsp_url" || true)
			_push_tg=$(uci_q get "cctv_bot.${cam_id}.push_tg" || true)
			_glob_ptg=$(uci_q get "cctv_bot.global.push_to_telegram" || true)
			_cam_tok=$(uci_q get "cctv_bot.${cam_id}.bot_token" || true)
			_cam_cid=$(uci_q get "cctv_bot.${cam_id}.chat_id" || true)
			_glob_tok=$(uci_q get "cctv_bot.global.bot_token" || true)
			_glob_cid=$(uci_q get "cctv_bot.global.chat_id" || true)
		else
			if [ "$_cam_present" = "1" ]; then
				if ! uci -c "${_snap_tmp}/cfg" -t "${_snap_tmp}/delta" export __tx_camera > "${_snap_tmp}/camera.exp" 2>/dev/null; then
					rm -rf "$_snap_tmp" 2>/dev/null || true
					printf 'SNAPSHOT_ERR\tuci_camera_parse_error\n'
					exit 0
				fi
				_cam_row=$(_parse_uci_export_pkg_for_cam "${_snap_tmp}/camera.exp" "$cam_id") || {
					rm -rf "$_snap_tmp" 2>/dev/null || true
					printf 'SNAPSHOT_ERR\tuci_camera_parse_error\n'
					exit 0
				}
				_c_ex=$(printf '%s' "$_cam_row" | awk -F'\t' '{print $1}')
				_c_type=$(printf '%s' "$_cam_row" | awk -F'\t' '{print $2}')
				_c_name=$(printf '%s' "$_cam_row" | awk -F'\t' '{print $3}')
				_c_path=$(printf '%s' "$_cam_row" | awk -F'\t' '{print $4}')
				_c_id=$(printf '%s' "$_cam_row" | awk -F'\t' '{print $5}')
				_c_mac=$(printf '%s' "$_cam_row" | awk -F'\t' '{print $9}')
				_c_ip=$(printf '%s' "$_cam_row" | awk -F'\t' '{print $10}')
				_c_rtsp=$(printf '%s' "$_cam_row" | awk -F'\t' '{print $11}')
			fi
			if [ "$_bot_present" = "1" ]; then
				if ! uci -c "${_snap_tmp}/cfg" -t "${_snap_tmp}/delta" export __tx_cctv_bot > "${_snap_tmp}/cctv_bot.exp" 2>/dev/null; then
					rm -rf "$_snap_tmp" 2>/dev/null || true
					printf 'SNAPSHOT_ERR\tuci_bot_parse_error\n'
					exit 0
				fi
				_bot_row=$(_parse_uci_export_pkg_for_cam "${_snap_tmp}/cctv_bot.exp" "$cam_id") || {
					rm -rf "$_snap_tmp" 2>/dev/null || true
					printf 'SNAPSHOT_ERR\tuci_bot_parse_error\n'
					exit 0
				}
				_b_ex=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $1}')
				_b_type=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $2}')
				_b_name=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $3}')
				_b_path=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $4}')
				_b_id=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $5}')
				_push_tg=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $6}')
				_cam_tok=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $7}')
				_cam_cid=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $8}')
				[ -z "$_c_mac" ] && _c_mac=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $9}')
				[ -z "$_c_ip" ] && _c_ip=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $10}')
				[ -z "$_c_rtsp" ] && _c_rtsp=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $11}')
				_glob_ptg=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $12}')
				_glob_tok=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $13}')
				_glob_cid=$(printf '%s' "$_bot_row" | awk -F'\t' '{print $14}')
			fi
			rm -rf "$_snap_tmp" 2>/dev/null || true
			# Positively verify camera section presence in loaded committed exports
			if ! { { [ "$_c_ex" = "1" ] && [ "$_c_type" = "camera" ]; } || { [ "$_b_ex" = "1" ] && [ "$_b_type" = "cctv_camera" ]; }; }; then
				printf 'DELETED\tnot_in_uci\n'
				exit 0
			fi
		fi

		_cname="${_b_name:-$_c_name}"
		[ -n "$_cname" ] || _cname="$cam_id"
		_cname=$(printf '%s' "$_cname" | tr '\t\r\n' '   ')

		# 1. Resolve NAS binding atomically from the single loaded committed snapshot!
		if [ -n "$_c_path" ] || [ -n "$_c_id" ]; then
			_np="$_c_path"
			_ni="$_c_id"
		else
			_np="$_b_path"
			_ni="$_b_id"
		fi
		_nas_st="NONE"; _nas_id=""; _nas_path=""; _nas_auth=""
		if [ -z "$_np" ]; then
			if [ -n "$_ni" ]; then
				_nas_st="MISMATCH"; _nas_id="$_ni"
			else
				_nas_st="NONE"
			fi
		elif [ -e "$mf" ] || [ -L "$mf" ]; then
			_ns_res=$(ucode - "$mf" "$_np" "$_ni" << 'UCODE_NAS_SNAP' 2>/dev/null
import { readfile } from 'fs';
function norm_dest(u) {
	u = replace(trim('' + (u || '')), /\/+$/, '');
	let m = match(u, /^([A-Za-z][A-Za-z0-9+.-]*):\/\/([^\/?#]*)(.*)$/);
	if (!m) return u;
	let scheme = lc(m[1]);
	let auth_host = m[2];
	let rest = replace(m[3] || '', /\/+$/, '');
	let at = -1;
	for (let i = length(auth_host) - 1; i >= 0; i--) {
		if (substr(auth_host, i, 1) == '@') { at = i; break; }
	}
	let hostport = (at != -1) ? substr(auth_host, at + 1) : auth_host;
	let host = hostport;
	let port = '';
	if (substr(hostport, 0, 1) == '[') {
		let rb = index(hostport, ']');
		if (rb != -1) {
			host = lc(substr(hostport, 0, rb + 1));
			let tail = substr(hostport, rb + 1);
			if (substr(tail, 0, 1) == ':') port = substr(tail, 1);
		}
	} else {
		let cp = index(hostport, ':');
		if (cp != -1) {
			host = lc(substr(hostport, 0, cp));
			port = substr(hostport, cp + 1);
		} else {
			host = lc(hostport);
		}
	}
	if (port == '') {
		if (scheme == 'ftp') port = '21';
		else if (scheme == 'ftps') port = '990';
		else if (scheme == 'http') port = '80';
		else if (scheme == 'https') port = '443';
	}
	return scheme + '://' + host + (port != '' ? (':' + port) : '') + rest;
}
function has_userinfo(u) {
	let m = match(trim('' + (u || '')), /^[A-Za-z][A-Za-z0-9+.-]*:\/\/([^\/?#]*)/);
	return !!(m && index(m[1], '@') != -1);
}
try {
	let raw = readfile(ARGV[0]);
	if (raw == null) { printf('ERR\tvault_read_failed\n'); exit(0); }
	let d = json(raw);
	if (type(d) != 'object') { printf('ERR\tvault_invalid_json\n'); exit(0); }
	let np = trim(ARGV[1] || '');
	let ni = trim(ARGV[2] || '');
	let arr = (type(d.nas_targets) == 'array') ? d.nas_targets : null;
	if (ni != '') {
		if (arr != null) {
			let found = null;
			for (let i = 0; i < length(arr); i++) {
				let n = arr[i] || {};
				if (trim(n.id || '') == ni) { found = n; break; }
			}
			if (!found || norm_dest(found.uri || '') != norm_dest(np)) {
				printf('MISMATCH\t%s\t%s\t\n', ni, np);
				exit(0);
			}
			let eff_auth = has_userinfo(np) ? '' : ('' + (found.auth || ''));
			printf('OK\t%s\t%s\t%s\n', ni, np, eff_auth);
			exit(0);
		}
		printf('OK\t%s\t%s\t\n', ni, np);
		exit(0);
	}
	// Legacy URI-only camera
	let eff_auth = '';
	if (!has_userinfo(np) && arr != null) {
		let tgt_exact = replace(np, /\/+$/, '');
		let tgt_norm = norm_dest(np);
		let matches = [];
		for (let i = 0; i < length(arr); i++) {
			let n = arr[i] || {};
			let nu = replace(trim(n.uri || ''), /\/+$/, '');
			if (nu == tgt_exact || (!has_userinfo(nu) && norm_dest(nu) == tgt_norm)) push(matches, '' + (n.auth || ''));
		}
		if (length(matches) == 1 && matches[0] != '') {
			eff_auth = matches[0];
		} else if (length(matches) > 1 && matches[0] != '') {
			let same = true;
			for (let j = 1; j < length(matches); j++) {
				if (matches[j] != matches[0]) { same = false; break; }
			}
			if (same) eff_auth = matches[0];
		}
	}
	printf('OK\t\t%s\t%s\n', np, eff_auth);
} catch(e) {
	printf('ERR\tvault_parse_error\n');
}
UCODE_NAS_SNAP
)
			if [ -z "$_ns_res" ]; then
				printf 'SNAPSHOT_ERR\tnas_ucode_failed\n'
				exit 0
			fi
			_nas_st=$(printf '%s' "$_ns_res" | awk -F'\t' '{print $1}')
			if [ "$_nas_st" = "ERR" ]; then
				_ns_err=$(printf '%s' "$_ns_res" | awk -F'\t' '{print $2}')
				printf 'SNAPSHOT_ERR\t%s\n' "${_ns_err:-vault_error}"
				exit 0
			fi
			_nas_id=$(printf '%s' "$_ns_res" | awk -F'\t' '{print $2}')
			_nas_path=$(printf '%s' "$_ns_res" | awk -F'\t' '{print $3}')
			_nas_auth=$(printf '%s' "$_ns_res" | awk -F'\t' '{print $4}')
		else
			_nas_st="OK"; _nas_id="$_ni"; _nas_path="$_np"; _nas_auth=""
		fi

		# 2. Resolve Telegram routing atomically from the SAME single loaded committed snapshot!
		[ -z "$_push_tg" ] && _push_tg="${_glob_ptg:-1}"
		case "$_cam_tok" in
			*\|*) _cam_cid="${_cam_tok#*|}"; _cam_tok="${_cam_tok%%|*}" ;;
		esac
		case "$_glob_tok" in
			*\|*) _glob_cid="${_glob_tok#*|}"; _glob_tok="${_glob_tok%%|*}" ;;
		esac
		_v_pair=""; _v_rc=0
		_v_pair=$(resolve_vault_master_tg_pair) || _v_rc=$?
		if [ "$_v_rc" -eq 3 ]; then
			printf 'SNAPSHOT_ERR\tvault_tg_read_error\n'
			exit 0
		fi
		_bt=""; _ci=""; _tg_unres="0"; _leg_pair=""
		if [ -n "$_cam_tok" ] && [ -n "$_cam_cid" ]; then
			_bt="$_cam_tok"; _ci="$_cam_cid"
		elif [ -n "$_cam_tok" ] && [ -z "$_cam_cid" ]; then
			if [ -n "$_glob_cid" ]; then
				_bt="$_cam_tok"; _ci="$_glob_cid"
			else
				_bt=""; _ci=""; _tg_unres="1"
			fi
		elif [ -z "$_cam_tok" ] && [ -n "$_cam_cid" ]; then
			_ci="$_cam_cid"
			if [ -n "$_glob_tok" ]; then
				_bt="$_glob_tok"
			elif [ "$_v_rc" -eq 0 ] && [ -n "$_v_pair" ]; then
				_bt="${_v_pair%%	*}"
			elif [ "$_v_rc" -eq 2 ]; then
				_bt=""; _ci=""; _tg_unres="1"
			elif _leg_pair=$(resolve_legacy_tg_pair); then
				_bt="${_leg_pair%%	*}"
			else
				_bt=""; _ci=""; _tg_unres="1"
			fi
		else
			if [ "$_v_rc" -eq 0 ] && [ -n "$_v_pair" ]; then
				_bt="${_v_pair%%	*}"
				_ci="${_v_pair#*	}"
			elif [ "$_v_rc" -eq 2 ]; then
				_bt=""; _ci=""
			elif [ -n "$_glob_tok" ] && [ -n "$_glob_cid" ]; then
				_bt="$_glob_tok"; _ci="$_glob_cid"
			elif _leg_pair=$(resolve_legacy_tg_pair); then
				_bt="${_leg_pair%%	*}"
				_ci="${_leg_pair#*	}"
			fi
		fi

		printf 'OK\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
			"$_cname" "$_nas_st" "$_nas_id" "$_nas_path" "$_nas_auth" "$_push_tg" "$_bt" "$_ci" "$_tg_unres" "$_c_mac" "$_c_ip" "$_c_rtsp"
	) || _snap_rc=$?

	if [ "$_snap_rc" -ne 0 ] || [ -z "$_snap_out" ]; then
		SNAP_STATUS="SNAPSHOT_ERR"
		SNAP_ERR_REASON="subprocess_failed"
		return 1
	fi
	SNAP_STATUS=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $1}')
	if [ "$SNAP_STATUS" = "SNAPSHOT_ERR" ]; then
		SNAP_ERR_REASON=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $2}')
		return 1
	elif [ "$SNAP_STATUS" = "DELETED" ]; then
		return 2
	elif [ "$SNAP_STATUS" != "OK" ]; then
		SNAP_STATUS="SNAPSHOT_ERR"
		SNAP_ERR_REASON="invalid_snapshot_tag"
		return 1
	fi
	SNAP_CAM_NAME=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $2}')
	SNAP_NAS_STATUS=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $3}')
	SNAP_NAS_ID=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $4}')
	SNAP_NAS_PATH=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $5}')
	SNAP_NAS_AUTH=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $6}')
	SNAP_PUSH_TG=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $7}')
	SNAP_TG_TOKEN=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $8}')
	SNAP_TG_CHAT_ID=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $9}')
	SNAP_TG_UNRESOLVED=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $10}')
	SNAP_CAM_MAC=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $11}')
	SNAP_CAM_IP=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $12}')
	SNAP_CAM_RTSP=$(printf '%s' "$_snap_out" | awk -F'\t' '{print $13}')
	SNAP_CAM_MAC_LC=$(printf '%s' "$SNAP_CAM_MAC" | tr 'A-Z' 'a-z')
	if [ -n "$SNAP_CAM_RTSP" ]; then
		SNAP_RTSP_HASH=$(printf '%s' "$SNAP_CAM_RTSP" | sha256sum 2>/dev/null | awk '{print $1}')
		[ -n "$SNAP_RTSP_HASH" ] || SNAP_RTSP_HASH="$SNAP_CAM_RTSP"
	else
		SNAP_RTSP_HASH="EMPTY"
	fi
	if [ -n "$SNAP_TG_TOKEN" ]; then
		SNAP_TG_TOKEN_HASH=$(printf '%s' "$SNAP_TG_TOKEN" | sha256sum 2>/dev/null | awk '{print $1}')
		[ -n "$SNAP_TG_TOKEN_HASH" ] || SNAP_TG_TOKEN_HASH="$SNAP_TG_TOKEN"
	else
		SNAP_TG_TOKEN_HASH="EMPTY"
	fi
	if [ "$SNAP_NAS_STATUS" = "MISMATCH" ]; then
		SNAP_NAS_FP="MISMATCH"
	elif [ "$SNAP_NAS_STATUS" = "OK" ] && [ -n "$SNAP_NAS_PATH" ]; then
		local _rc_extra="" _rc_fp_rc=0
		case "$SNAP_NAS_PATH" in
			/*|adb://*|ftp://*|ftps://*|http://*|https://*) ;;
			*:*)
				_rc_extra=$(compute_rclone_remote_fp "$SNAP_NAS_PATH") || _rc_fp_rc=$?
				if [ "$_rc_fp_rc" -ne 0 ] || [ "$_rc_extra" = "UNRESOLVED" ] || [ -z "$_rc_extra" ]; then
					SNAP_NAS_FP="UNRESOLVED"
					return 0
				fi
				;;
		esac
		# Non-plaintext SHA-256 fingerprint of effective account (id + effective URI + effective auth + recursive rclone config dump + RCLONE_* SHA-256!)
		SNAP_NAS_FP=$(printf '%s\n%s\n%s\n%s' "$SNAP_NAS_ID" "$SNAP_NAS_PATH" "$SNAP_NAS_AUTH" "$_rc_extra" | sha256sum 2>/dev/null | awk '{print $1}')
	else
		SNAP_NAS_FP="NONE"
	fi
	return 0
}

# Resolve camera existence, identity (mac/ip/rtsp), NAS (id, uri, auth, fp), AND Telegram (push_tg, token, chat_id, unresolved)
# from ONE atomic committed Vault+UCI snapshot under shared VAULT_LOCK (P1-15, N05)!
resolve_cam_dispatch_snapshot() {
	local cam_id="$1" vlock="${CCTV_VAULT_LOCK:-${LOCK_DIR}/doanduy_vault.lock}" _rc=0
	mkdir -p "$(dirname "$vlock")" 2>/dev/null || true
	if command -v flock >/dev/null 2>&1; then
		if ! { command exec 6>>"$vlock"; } 2>/dev/null; then
			SNAP_STATUS="SNAPSHOT_ERR"; SNAP_ERR_REASON="lock_open_failed"; return 1
		fi
		local _vl=0
		while ! flock -s -n 6 2>/dev/null; do
			_vl=$((_vl + 1))
			if [ "$_vl" -ge 5 ]; then
				{ command exec 6>&-; } 2>/dev/null || true
				SNAP_STATUS="SNAPSHOT_ERR"; SNAP_ERR_REASON="lock_busy"; return 1
			fi
			sleep 1
		done
		_resolve_cam_dispatch_snapshot_locked "$cam_id" || _rc=$?
		{ command exec 6>&-; } 2>/dev/null || true
		return "$_rc"
	fi
	_resolve_cam_dispatch_snapshot_locked "$cam_id"
}

webdav_verify_remote_sha256() {
	local cfg_url="$1" nas_auth="$2" cfg_auth="$3" local_sz="$4" loc_sha="$5"
	local v_ok=0 h_out="" h_rc=1 h_code="" h_len="" head_bad=0
	if [ -n "$nas_auth" ]; then
		h_out=$(printf 'url = "%s"\nuser = "%s"\n' "$cfg_url" "$cfg_auth" | "$CURL_BIN" -4 -g -sS -I --connect-timeout 8 -m 15 -w '\nHTTP_CODE:%{http_code}\n' -K - 2>/dev/null) && h_rc=0
	else
		h_out=$(printf 'url = "%s"\n' "$cfg_url" | "$CURL_BIN" -4 -g -sS -I --connect-timeout 8 -m 15 -w '\nHTTP_CODE:%{http_code}\n' -K - 2>/dev/null) && h_rc=0
	fi
	h_code=$(printf '%s\n' "$h_out" | awk -F: '/^HTTP_CODE:/{print $2}' | tail -n 1 | tr -dc '0-9')
	h_len=$(printf '%s\n' "$h_out" | awk 'BEGIN{IGNORECASE=1} /^Content-Length:/{gsub(/[^0-9]/,"",$2); v=$2} END{print v}')
	if [ "$h_rc" -eq 0 ] && [ "$h_code" = "200" ] && [ -n "$h_len" ] && [ -n "$local_sz" ] && [ "$h_len" != "$local_sz" ]; then
		head_bad=1
	fi
	if [ "$head_bad" -eq 0 ] && [ -n "$local_sz" ] && [ "$local_sz" -gt 0 ] 2>/dev/null && [ -n "$loc_sha" ]; then
		local rem_sha="" _vdir="" vrc_f="" vhdr_f="" max_read=0 g_rc=1 g_code=""
		_vdir=$(umask 077 && mktemp -d /tmp/.cctv_vfy.XXXXXX 2>/dev/null || true)
		[ -n "$_vdir" ] && [ -d "$_vdir" ] && [ ! -L "$_vdir" ] || return 1
		vrc_f="${_vdir}/rc"
		vhdr_f="${_vdir}/hdr"
		max_read=$(( local_sz + 1 ))
		if [ -n "$nas_auth" ]; then
			rem_sha=$( ( printf 'url = "%s"\nuser = "%s"\n' "$cfg_url" "$cfg_auth" | "$CURL_BIN" -4 -g -fsS --connect-timeout 10 -m 120 -D "$vhdr_f" -K - 2>/dev/null; printf '%d' $? > "$vrc_f" ) | head -c "$max_read" | sha256sum 2>/dev/null | awk '{print $1}' )
		else
			rem_sha=$( ( printf 'url = "%s"\n' "$cfg_url" | "$CURL_BIN" -4 -g -fsS --connect-timeout 10 -m 120 -D "$vhdr_f" -K - 2>/dev/null; printf '%d' $? > "$vrc_f" ) | head -c "$max_read" | sha256sum 2>/dev/null | awk '{print $1}' )
		fi
		g_rc=$(cat "$vrc_f" 2>/dev/null || echo 1)
		g_code=$(awk '/^HTTP\/[0-9.]+[[:space:]]+[0-9]{3}/{code=$2} END{print code}' "$vhdr_f" 2>/dev/null | tr -dc '0-9')
		if [ "$g_rc" = "0" ] && [ "$g_code" = "200" ] && ! grep -qi '^Content-Range:' "$vhdr_f" 2>/dev/null && [ -n "$rem_sha" ] && [ "$rem_sha" = "$loc_sha" ]; then
			v_ok=1
		fi
		rm -rf "$_vdir" 2>/dev/null || true
	fi
	[ "$v_ok" = "1" ] && return 0 || return 1
}

archive_to_nas() {
	local cam_id="$1" video_file="$2" nas_path="$3" nas_auth="${4:-}" nas_id="${5:-}" auth_resolved="${6:-0}"
	[ -n "$nas_path" ] || return 1
	local day_dir base_fn arch_fn rc_bin="" safe_cam="" clip_sha="" local_sz=""
	day_dir=$(date '+%Y-%m-%d' 2>/dev/null || echo "archive")
	base_fn=$(basename "$video_file")
	local_sz=$(wc -c < "$video_file" 2>/dev/null | tr -dc '0-9')
	# Require full 64-hex SHA-256 BEFORE publishing to ANY NAS backend (fail retryable if hashing fails — NEVER fall back to colliding bare basename!)
	clip_sha=$(sha256sum "$video_file" 2>/dev/null | awk '{print $1}')
	if ! printf '%s' "$clip_sha" | grep -qE '^[0-9a-fA-F]{64}$'; then
		logger -t cctv_bot "⚠️ Không thể tính mã băm SHA-256 cho ${video_file} — tạm hoãn tải NAS để tránh ghi đè!"
		return 1
	fi
	arch_fn="$base_fn"
	case "$base_fn" in
		*_"${clip_sha}".mkv|*_"${clip_sha}") ;;
		*.mkv)
			arch_fn="${base_fn%.mkv}_${clip_sha}.mkv"
			;;
		*)
			arch_fn="${base_fn}_${clip_sha}"
			;;
	esac
	safe_cam=$(printf '%s' "$cam_id" | tr -cd 'A-Za-z0-9_-')
	[ -z "$safe_cam" ] && safe_cam="cam"
	if [ "$auth_resolved" != "1" ] && [ -z "$nas_auth" ]; then
		nas_auth=$(lookup_nas_auth "$nas_path" "$nas_id")
	fi
	local nas_disp=$(redact_nas_uri "$nas_path")

	case "$nas_path" in
		/*)
			if ! is_mounted_mnt_path "$nas_path"; then
				logger -t cctv_bot "⚠️ NAS chưa mount tại ${nas_disp} (bỏ qua ghi để tránh tràn bộ nhớ flash/RAM)"
				return 1
			fi
			local mnt_root="" mnt_root_real="" root_dev="" mnt_dev="" rel_sub=""
			mnt_root=$(printf '%s' "$nas_path" | awk -F/ '{print "/"$2"/"$3}')
			mnt_root_real=$(readlink -f "$mnt_root" 2>/dev/null || echo "$mnt_root")
			if [ -z "${CCTV_ALLOW_UNMOUNTED_LOCAL:-}" ]; then
				root_dev=$(stat -c '%d' / 2>/dev/null || df -P / 2>/dev/null | awk 'NR==2{print $1}')
				mnt_dev=$(stat -c '%d' "$mnt_root" 2>/dev/null || df -P "$mnt_root" 2>/dev/null | awk 'NR==2{print $1}')
				if [ -z "$mnt_dev" ] || [ "$mnt_dev" = "$root_dev" ]; then
					logger -t cctv_bot "⚠️ Mount NAS (${mnt_root}) trùng thiết bị rootfs — từ chối ghi để bảo vệ bộ nhớ router!"
					return 1
				fi
				rel_sub="${nas_path#${mnt_root}}"
				rel_sub="${rel_sub#/}"
				rel_sub="${rel_sub%/}"
				[ -n "$rel_sub" ] && rel_sub="${rel_sub}/${safe_cam}/${day_dir}" || rel_sub="${safe_cam}/${day_dir}"
			else
				mnt_root="${nas_path%/}"
				mnt_root_real=$(readlink -f "$mnt_root" 2>/dev/null || echo "$mnt_root")
				mkdir -p "$mnt_root" 2>/dev/null || return 1
				rel_sub="${safe_cam}/${day_dir}"
			fi
			# Pin target mount directory via cd + device-ID verification,
			# publish atomically via ln -T (when supported) or kernel O_CREAT|O_EXCL (NEVER plain BusyBox ln onto an existing dir!),
			# verify regular non-symlink non-dir file + size/hash, and ALWAYS sync leaf dir + EVERY ancestor through pinned NAS root (P1-06, P1-16)!
			local _pub_dst=""
			_pub_dst=$(
				cd "$mnt_root" 2>/dev/null || exit 1
				_mnt_cwd_real=$(pwd -P 2>/dev/null || readlink -f . 2>/dev/null || echo "$mnt_root_real")
				_mnt_root_devino=$(stat -c '%d:%i' . 2>/dev/null || true)
				if [ -z "${CCTV_ALLOW_UNMOUNTED_LOCAL:-}" ]; then
					_cur_dev=$(stat -c '%d' . 2>/dev/null || df -P . 2>/dev/null | awk 'NR==2{print $1}')
					[ -n "$_cur_dev" ] && [ "$_cur_dev" = "$mnt_dev" ] && [ "$_cur_dev" != "$root_dev" ] || exit 1
				fi
				_anc_steps=0
				_old_ifs="$IFS"; IFS='/'
				for _seg in $rel_sub; do
					[ -n "$_seg" ] && _anc_steps=$((_anc_steps + 1))
				done
				IFS="$_old_ifs"
				mkdir -p "./${rel_sub}" 2>/dev/null || exit 1
				cd "./${rel_sub}" 2>/dev/null || exit 1
				_sync_pinned_nas_ancestors() {
					local _steps="$1" _k=0 _src=0 _dnow="" _dino=""
					while [ "$_k" -le "$_steps" ]; do
						if [ -z "${CCTV_ALLOW_UNMOUNTED_LOCAL:-}" ]; then
							_dnow=$(stat -c '%d' . 2>/dev/null || true)
							[ -n "$_dnow" ] && [ "$_dnow" = "$mnt_dev" ] && [ "$_dnow" != "$root_dev" ] || return 1
							is_mounted_mnt_path "$nas_path" || return 1
						fi
						if [ "$_k" -eq "$_steps" ] && [ -n "$_mnt_root_devino" ]; then
							_dino=$(stat -c '%d:%i' . 2>/dev/null || true)
							[ "$_dino" = "$_mnt_root_devino" ] || return 1
						fi
						_src=0
						sync_path_strict "." || _src=$?
						if [ "$_src" -eq 2 ]; then
							command -v sync >/dev/null 2>&1 && sync 2>/dev/null || true
							_src=0
							sync_path_strict "." || _src=$?
						fi
						[ "$_src" -eq 0 ] || return 1
						[ "$_k" -lt "$_steps" ] && { cd .. 2>/dev/null || return 1; }
						_k=$((_k + 1))
					done
					return 0
				}
				_real_cwd=$(pwd -P 2>/dev/null || readlink -f . 2>/dev/null || echo "")
				if [ -z "${CCTV_ALLOW_UNMOUNTED_LOCAL:-}" ]; then
					_cur_dev=$(stat -c '%d' . 2>/dev/null || df -P . 2>/dev/null | awk 'NR==2{print $1}')
					[ -n "$_cur_dev" ] && [ "$_cur_dev" = "$mnt_dev" ] && [ "$_cur_dev" != "$root_dev" ] || exit 1
					case "$_real_cwd" in
						"${mnt_root}"|"${mnt_root}"/*|"${mnt_root_real}"|"${mnt_root_real}"/*) ;;
						*) exit 1 ;;
					esac
				fi
				_tmp_rel=".${arch_fn}.tmp.$$"
				_cand_rel="$arch_fn"
				_ci=0
				_pub_ok=0
				_has_ln_t=0
				if ln --help 2>&1 | grep -qE '(^|[[:space:]])-T([[:space:],]|$)'; then
					_has_ln_t=1
				fi
				if ! cp "$video_file" "./${_tmp_rel}" 2>/dev/null; then
					rm -f "./${_tmp_rel}" 2>/dev/null || true
					exit 1
				fi
				if ! sync_path_strict "./${_tmp_rel}"; then
					rm -f "./${_tmp_rel}" 2>/dev/null || true
					exit 1
				fi
				if [ -z "${CCTV_ALLOW_UNMOUNTED_LOCAL:-}" ]; then
					_cur_dev=$(stat -c '%d' . 2>/dev/null || df -P . 2>/dev/null | awk 'NR==2{print $1}')
					if [ "$_cur_dev" != "$mnt_dev" ] || ! is_mounted_mnt_path "$nas_path"; then
						rm -f "./${_tmp_rel}" 2>/dev/null || true
						exit 1
					fi
				fi
				_create_excl_copy() {
					local _src="$1" _dst="$2"
					[ ! -d "$_dst" ] && [ ! -L "$_dst" ] || return 17
					if command -v lua >/dev/null 2>&1 && printf 'require("nixio")\n' | lua - >/dev/null 2>&1; then
						lua - "$_src" "$_dst" 2>/dev/null << 'EOF_OEXCL'
local n = require("nixio")
local src, dst = arg[1], arg[2]
local sf = io.open(src, "rb")
if not sf then os.exit(1) end
local flags = n.open_flags("wronly", "creat", "excl")
local df, errno = n.open(dst, flags, "0600")
if not df then
	sf:close()
	if errno == 17 then os.exit(17) end
	os.exit(1)
end
while true do
	local chunk = sf:read(65536)
	if not chunk or #chunk == 0 then break end
	if df.writeall then
		if not df:writeall(chunk) then
			df:close(); sf:close(); os.remove(dst); os.exit(1)
		end
	else
		local pos, total = 1, #chunk
		while pos <= total do
			local nw = df:write(chunk:sub(pos))
			if not nw or nw <= 0 then
				df:close(); sf:close(); os.remove(dst); os.exit(1)
			end
			pos = pos + nw
		end
	end
end
sf:close()
local sok = df:sync()
df:close()
if not sok then os.remove(dst); os.exit(1) end
os.exit(0)
EOF_OEXCL
						return $?
					fi
					if ( umask 077; set -C; cat "$_src" > "$_dst" ) 2>/dev/null; then
						return 0
					fi
					[ -e "$_dst" ] || [ -L "$_dst" ] || [ -d "$_dst" ] && return 17
					return 1
				}
				_verify_wired_dst() {
					local _vp="$1" _vsz="" _vsha=""
					[ -f "$_vp" ] && [ ! -L "$_vp" ] && [ ! -d "$_vp" ] || return 1
					_vsz=$(wc -c < "$_vp" 2>/dev/null | tr -dc '0-9')
					[ -n "$_vsz" ] && [ "$_vsz" = "$local_sz" ] || return 1
					_vsha=$(sha256sum "$_vp" 2>/dev/null | awk '{print $1}')
					[ -n "$_vsha" ] && [ "$_vsha" = "$clip_sha" ] || return 1
					return 0
				}
				while [ "$_ci" -lt 32 ]; do
					if [ -d "./${_cand_rel}" ] || [ -L "./${_cand_rel}" ]; then
						_ci=$((_ci + 1))
						case "$arch_fn" in
							*.mkv) _cand_rel="${arch_fn%.mkv}_dup${_ci}.mkv" ;;
							*) _cand_rel="${arch_fn}_dup${_ci}" ;;
						esac
						continue
					fi
					if [ ! -e "./${_cand_rel}" ]; then
						if [ "$_has_ln_t" = "1" ] && ln -T "./${_tmp_rel}" "./${_cand_rel}" 2>/dev/null; then
							if _verify_wired_dst "./${_cand_rel}"; then
								rm -f "./${_tmp_rel}" 2>/dev/null || true
								_pub_ok=1
								break
							fi
							rm -f "./${_tmp_rel}" 2>/dev/null || true
							exit 1
						fi
						_erc=0
						_create_excl_copy "./${_tmp_rel}" "./${_cand_rel}" || _erc=$?
						if [ "$_erc" -eq 0 ]; then
							if _verify_wired_dst "./${_cand_rel}"; then
								rm -f "./${_tmp_rel}" 2>/dev/null || true
								_pub_ok=1
								break
							fi
							rm -f "./${_cand_rel}" "./${_tmp_rel}" 2>/dev/null || true
							exit 1
						elif [ "$_erc" -ne 17 ]; then
							rm -f "./${_tmp_rel}" 2>/dev/null || true
							exit 1
						fi
					fi
					if _verify_wired_dst "./${_cand_rel}"; then
						rm -f "./${_tmp_rel}" 2>/dev/null || true
						_pub_ok=1
						break
					fi
					_ci=$((_ci + 1))
					case "$arch_fn" in
						*.mkv) _cand_rel="${arch_fn%.mkv}_dup${_ci}.mkv" ;;
						*) _cand_rel="${arch_fn}_dup${_ci}" ;;
					esac
				done
				rm -f "./${_tmp_rel}" 2>/dev/null || true
				if [ "$_pub_ok" = "1" ] && _verify_wired_dst "./${_cand_rel}" && sync_path_strict "./${_cand_rel}"; then
					# P1-16: Walk ancestors strictly via relative `..` while validating dev & root dev:ino at every hop (never reopen pathnames!)
					if _sync_pinned_nas_ancestors "$_anc_steps"; then
						printf '%s/%s' "$_real_cwd" "$_cand_rel"
						exit 0
					fi
				fi
				exit 1
			)
			if [ $? -eq 0 ] && [ -n "$_pub_dst" ]; then
				logger -t cctv_bot "✅ Đã lưu & đồng bộ bền vững NAS có dây (${safe_cam}): ${_pub_dst}"
				return 0
			fi
			logger -t cctv_bot "⚠️ Lỗi ghi/đồng bộ bền vững vào NAS (${nas_disp}) cho ${safe_cam}"
			return 1
			;;
		adb://*)
			local rest="${nas_path#adb://}"
			local serial="${rest%%/*}"
			local rpath=""
			if [ "$rest" != "$serial" ]; then
				rpath="/${rest#*/}"
			else
				rpath="/sdcard/CCTV"
			fi
			serial=$(printf '%s' "$serial" | tr -cd 'A-Za-z0-9._:-')
			rpath=$(printf '%s' "$rpath" | tr -cd 'A-Za-z0-9_./-')
			case "$rpath" in
				/sdcard/*|/storage/*) ;;
				*) rpath="/sdcard/CCTV" ;;
			esac
			local rdir_adb="${rpath%/}/${safe_cam}/${day_dir}"
			local dst_adb="${rdir_adb}/${arch_fn}"
			local _adb_rand=""
			if [ -r /dev/urandom ] && command -v hexdump >/dev/null 2>&1; then
				_adb_rand=$(hexdump -n 4 -e '4/1 "%02x"' /dev/urandom 2>/dev/null || true)
			fi
			[ -n "$_adb_rand" ] || _adb_rand=$(awk '{gsub(/[^0-9]/,"",$1); print $1}' /proc/uptime 2>/dev/null || date +%s 2>/dev/null || echo 0)
			local tmp_adb="${dst_adb}.partial.$$.${_adb_rand}"
			local adb_opts=""
			[ -n "$serial" ] && [ "$serial" != "auto" ] && adb_opts="-s $serial"
			# P1-06 + R8-07: Push to ${final}.partial.$$.<rand>, verify remote digest & size,
			# serialize publication under ${final}.publock, use strict non-clobbering ln -T / O_EXCL copy (NEVER bare ln onto ambiguous path or unchecked mv!),
			# quarantine any corrupt/partial leftover, and verify final file size + SHA-256!
			local _adb_tok="${$}_${_adb_rand}"
			local _adb_pub_cmd="f='${dst_adb}'; t='${tmp_adb}'; want='${clip_sha}'; wantsz='${local_sz}'; lk='${dst_adb}.publock'; lkr='${dst_adb}.publock.reclaim'; tok='${_adb_tok}'; \
if [ ! -f \"\$t\" ] || [ -L \"\$t\" ] || [ -d \"\$t\" ]; then rm -f \"\$t\" 2>/dev/null; exit 18; fi; \
tsz=\$(wc -c < \"\$t\" 2>/dev/null | tr -dc '0-9'); \
if [ -z \"\$tsz\" ] || [ \"\$tsz\" != \"\$wantsz\" ]; then rm -f \"\$t\" 2>/dev/null; exit 18; fi; \
if command -v sha256sum >/dev/null 2>&1; then th=\$(sha256sum \"\$t\" 2>/dev/null | cut -d' ' -f1); if [ -n \"\$th\" ] && [ \"\$th\" != \"\$want\" ]; then rm -f \"\$t\" 2>/dev/null; exit 18; fi; fi; \
if [ -d \"\$f\" ] || [ -L \"\$f\" ]; then rm -f \"\$t\" 2>/dev/null; exit 20; fi; \
_got_lk=0; _li=0; \
if command -v flock >/dev/null 2>&1 && { exec 9>>\"\${f}.pubflock\"; } 2>/dev/null; then \
  while [ \"\$_li\" -lt 15 ]; do \
    if flock -x -n 9 2>/dev/null; then _got_lk=1; break; fi; \
    _li=\$((_li + 1)); sleep 1; \
  done; \
  if [ \"\$_got_lk\" != \"1\" ]; then rm -f \"\$t\" 2>/dev/null; exit 17; fi; \
else \
  while [ \"\$_li\" -lt 10 ]; do \
    if mkdir \"\$lkr\" 2>/dev/null; then \
      printf '%s\n' \"\$\$\" > \"\${lkr}/pid\" 2>/dev/null || true; \
      if mkdir \"\$lk\" 2>/dev/null; then \
        if printf '%s\n' \"\$tok\" > \"\${lk}/owner\" 2>/dev/null; then _got_lk=1; rm -rf \"\$lkr\" 2>/dev/null || true; break; fi; \
        rm -rf \"\$lk\" \"\$lkr\" 2>/dev/null || true; rm -f \"\$t\" 2>/dev/null; exit 17; \
      elif [ -d \"\$lk\" ]; then \
        _now_s=\$(date +%s 2>/dev/null || echo 0); _lk_s=\$(stat -c '%Y' \"\${lk}/owner\" 2>/dev/null || stat -c '%Y' \"\$lk\" 2>/dev/null || echo 0); _old_own=\$(cat \"\${lk}/owner\" 2>/dev/null || true); \
        _lk_stale=0; \
        case \"\$_now_s:\$_lk_s\" in ''|*[!0-9:]*) ;; *) \
          if [ \"\$_now_s\" -gt 0 ] && [ \"\$_lk_s\" -gt 0 ] && [ \$(( _now_s - _lk_s )) -gt 120 ]; then \
            if [ -n \"\$_old_own\" ] || [ ! -e \"\${lk}/owner\" ]; then _lk_stale=1; fi; \
          fi ;; esac; \
        if [ \"\$_lk_stale\" = \"1\" ] && [ \"\$(cat \"\${lkr}/pid\" 2>/dev/null)\" = \"\$\$\" ] && mv \"\$lk\" \"\${lk}.dead.\${tok}\" 2>/dev/null; then \
          _dead_s=\$(stat -c '%Y' \"\${lk}.dead.\${tok}/owner\" 2>/dev/null || stat -c '%Y' \"\${lk}.dead.\${tok}\" 2>/dev/null || echo 0); \
          _dead_own=\$(cat \"\${lk}.dead.\${tok}/owner\" 2>/dev/null || true); \
          if [ \"\$_dead_own\" = \"\$_old_own\" ] && [ -n \"\$_dead_s\" ] && [ \"\$_dead_s\" -gt 0 ] && [ \$(( _now_s - _dead_s )) -gt 120 ]; then \
            rm -rf \"\${lk}.dead.\${tok}\" 2>/dev/null || true; \
            if mkdir \"\$lk\" 2>/dev/null; then \
              if printf '%s\n' \"\$tok\" > \"\${lk}/owner\" 2>/dev/null; then _got_lk=1; rm -rf \"\$lkr\" 2>/dev/null || true; break; fi; \
              rm -rf \"\$lk\" 2>/dev/null || true; \
            fi; \
          else \
            mv \"\${lk}.dead.\${tok}\" \"\$lk\" 2>/dev/null || true; \
          fi; \
        fi; \
      fi; \
      rm -rf \"\$lkr\" 2>/dev/null || true; \
    elif [ -d \"\$lkr\" ]; then \
      _now_r=\$(date +%s 2>/dev/null || echo 0); _r_s=\$(stat -c '%Y' \"\$lkr\" 2>/dev/null || echo 0); _r_pid=\$(cat \"\${lkr}/pid\" 2>/dev/null || true); \
      _r_alive=0; case \"\$_r_pid\" in ''|*[!0-9]*) ;; *) kill -0 \"\$_r_pid\" 2>/dev/null && _r_alive=1 ;; esac; \
      case \"\$_now_r:\$_r_s\" in ''|*[!0-9:]*) ;; *) [ \"\$_r_alive\" = \"0\" ] && [ \"\$_now_r\" -gt 0 ] && [ \"\$_r_s\" -gt 0 ] && [ \$(( _now_r - _r_s )) -gt 120 ] && mv \"\$lkr\" \"\${lkr}.dead.\${tok}\" 2>/dev/null && rm -rf \"\${lkr}.dead.\${tok}\" 2>/dev/null || true ;; esac; \
    fi; \
    _li=\$((_li + 1)); sleep 1; \
  done; \
  if [ \"\$_got_lk\" != \"1\" ]; then rm -f \"\$t\" 2>/dev/null; exit 17; fi; \
  trap 'if [ -f \"\${lk}/owner\" ] && [ \"\$(cat \"\${lk}/owner\" 2>/dev/null)\" = \"\$tok\" ]; then rm -rf \"\$lk\" 2>/dev/null || true; fi' EXIT INT TERM; \
  if [ ! -f \"\${lk}/owner\" ] || [ \"\$(cat \"\${lk}/owner\" 2>/dev/null)\" != \"\$tok\" ]; then rm -f \"\$t\" 2>/dev/null; exit 17; fi; \
fi; \
_verify_f() { \
  [ -f \"\$f\" ] && [ ! -L \"\$f\" ] && [ ! -d \"\$f\" ] || return 1; \
  fsz=\$(wc -c < \"\$f\" 2>/dev/null | tr -dc '0-9'); \
  [ \"\$fsz\" = \"\$wantsz\" ] || return 1; \
  if command -v sha256sum >/dev/null 2>&1; then \
    fh=\$(sha256sum \"\$f\" 2>/dev/null | cut -d' ' -f1); \
    [ \"\$fh\" = \"\$want\" ] || return 1; \
  fi; \
  return 0; \
}; \
if [ -d \"\$f\" ] || [ -L \"\$f\" ]; then rm -f \"\$t\" 2>/dev/null; exit 20; fi; \
if [ -e \"\$f\" ]; then \
  if _verify_f; then rm -f \"\$t\" 2>/dev/null; exit 0; fi; \
  rm -f \"\$t\" 2>/dev/null; exit 17; \
fi; \
if ln --help 2>&1 | grep -q -- '-T' && ln -T \"\$t\" \"\$f\" 2>/dev/null; then \
  if _verify_f; then rm -f \"\$t\" 2>/dev/null; exit 0; fi; \
  rm -f \"\$f\" 2>/dev/null; \
fi; \
if [ ! -e \"\$f\" ] && [ ! -L \"\$f\" ] && ( umask 077; set -C; cat < \"\$t\" > \"\$f\" ) 2>/dev/null; then \
  if _verify_f; then rm -f \"\$t\" 2>/dev/null; exit 0; fi; \
  rm -f \"\$f\" 2>/dev/null; \
fi; \
rm -f \"\$t\" 2>/dev/null; exit 19"
			if command -v "$ADB_BIN" >/dev/null 2>&1 && \
			   timeout -k 5 60 "$ADB_BIN" $adb_opts shell mkdir -p "$rdir_adb" >/dev/null 2>&1 8>&- 9>&- && \
			   timeout -k 5 120 "$ADB_BIN" $adb_opts push "$video_file" "$tmp_adb" >/dev/null 2>&1 8>&- 9>&- && \
			   timeout -k 5 60 "$ADB_BIN" $adb_opts shell "$_adb_pub_cmd" >/dev/null 2>&1 8>&- 9>&-; then
				logger -t cctv_bot "✅ Đã lưu NAS điện thoại ADB (${safe_cam}): ${dst_adb}"
				return 0
			fi
			command -v "$ADB_BIN" >/dev/null 2>&1 && timeout -k 2 15 "$ADB_BIN" $adb_opts shell rm -f "$tmp_adb" >/dev/null 2>&1 8>&- 9>&- || true
			logger -t cctv_bot "⚠️ Lỗi đẩy NAS điện thoại ADB (${nas_disp}) cho ${safe_cam}"
			return 1
			;;
		ftp://*|ftps://*)
			local _ftp_rand=""
			if [ -r /dev/urandom ] && command -v hexdump >/dev/null 2>&1; then
				_ftp_rand=$(hexdump -n 8 -e '8/1 "%02x"' /dev/urandom 2>/dev/null || true)
			fi
			[ -n "$_ftp_rand" ] || _ftp_rand="$(date +%s 2>/dev/null || echo 0)_$$_$(awk '{gsub(/[^0-9]/,"",$1); print $1}' /proc/uptime 2>/dev/null || echo 0)"
			local ftp_dir_url="${nas_path%/}/${safe_cam}/${day_dir}/"
			local ftp_root_url="" ftp_rel_dir_raw="" ftp_rel_dir=""
			ftp_root_url=$(printf '%s' "$ftp_dir_url" | sed -n 's|^\(ftps\?://[^/]*\).*$|\1/|p')
			[ -n "$ftp_root_url" ] || return 1
			ftp_rel_dir_raw=$(printf '%s' "$ftp_dir_url" | sed 's|^ftps\?://[^/]*/\?||; s|/$||')
			ftp_rel_dir=$(printf '%s' "$ftp_rel_dir_raw" | awk '{
				s = $0; out = ""
				while (length(s) > 0) {
					if (substr(s, 1, 1) == "%" && match(substr(s, 2, 2), /^[0-9A-Fa-f][0-9A-Fa-f]$/)) {
						val = strtonum("0x" substr(s, 2, 2))
						if (val == 0 || val == 10 || val == 13) exit 1
						out = out sprintf("%c", val)
						s = substr(s, 4)
					} else {
						out = out substr(s, 1, 1)
						s = substr(s, 2)
					}
				}
				printf "%s", out
			}' 2>/dev/null) || {
				# POSIX BusyBox awk fallback without strtonum
				ftp_rel_dir=$(printf '%s' "$ftp_rel_dir_raw" | awk 'BEGIN{for(i=0;i<16;i++){h[sprintf("%x",i)]=i;h[sprintf("%X",i)]=i}}{
					s=$0; out=""
					for(i=1;i<=length(s);i++){
						c=substr(s,i,1)
						if(c=="%" && substr(s,i+1,1) in h && substr(s,i+2,1) in h){
							v=h[substr(s,i+1,1)]*16+h[substr(s,i+2,1)]
							if(v==0||v==10||v==13) exit 1
							out=out sprintf("%c",v); i+=2
						} else { out=out c }
					}
					printf "%s", out
				}' 2>/dev/null) || return 1
			}
			local ftp_url="${ftp_dir_url}${arch_fn}"
			local _ftp_slot="${arch_fn%.mkv}_${_ftp_rand}"
			local _ftp_slot_path="${ftp_rel_dir:+${ftp_rel_dir}/}${_ftp_slot}"
			local ftp_pub_url="${ftp_dir_url}${_ftp_slot}/${arch_fn}"
			local ftp_tmp_rel=".${arch_fn}.tmp.$$.${_ftp_rand}"
			local ftp_tmp_url="${ftp_dir_url}${_ftp_slot}/${ftp_tmp_rel}"
			local cfg_url cfg_pub_url cfg_tmp_url cfg_dir_url cfg_root_url cfg_auth _fhead="" _fh_rc=0
			cfg_url=$(curl_cfg_escape "$ftp_url")
			cfg_pub_url=$(curl_cfg_escape "$ftp_pub_url")
			cfg_tmp_url=$(curl_cfg_escape "$ftp_tmp_url")
			cfg_dir_url=$(curl_cfg_escape "$ftp_dir_url")
			cfg_root_url=$(curl_cfg_escape "$ftp_root_url")
			cfg_auth=$(curl_cfg_escape "$nas_auth")
			_ftp_verify_url() {
				local _vcfg_u="$1" _frem_sha="" _fvrc_f="" _fg_rc=1 _fmax=$(( ${local_sz:-0} + 1 ))
				_fvrc_f=$(mktemp /tmp/.cctv_fvrc.XXXXXX 2>/dev/null || true)
				[ -n "$_fvrc_f" ] || return 1
				if [ -n "$nas_auth" ]; then
					_frem_sha=$( ( printf 'url = "%s"\nuser = "%s"\n' "$_vcfg_u" "$cfg_auth" | "$CURL_BIN" -4 -g -fsS --connect-timeout 10 -m 120 -K - 2>/dev/null; printf '%d' $? > "$_fvrc_f" ) | head -c "$_fmax" | sha256sum 2>/dev/null | awk '{print $1}' )
				else
					_frem_sha=$( ( printf 'url = "%s"\n' "$_vcfg_u" | "$CURL_BIN" -4 -g -fsS --connect-timeout 10 -m 120 -K - 2>/dev/null; printf '%d' $? > "$_fvrc_f" ) | head -c "$_fmax" | sha256sum 2>/dev/null | awk '{print $1}' )
				fi
				_fg_rc=$(cat "$_fvrc_f" 2>/dev/null || echo 1)
				rm -f "$_fvrc_f" 2>/dev/null || true
				[ "$_fg_rc" = "0" ] && [ -n "$_frem_sha" ] && [ "$_frem_sha" = "$clip_sha" ]
			}
			_ftp_cleanup_tmp() {
				if [ -n "$nas_auth" ]; then
					printf 'url = "%s"\nuser = "%s"\n' "$cfg_root_url" "$cfg_auth" | "$CURL_BIN" -4 -g -I -sS --connect-timeout 5 -m 10 -Q "-DELE ${_ftp_slot_path}/${ftp_tmp_rel}" -Q "-RMD ${_ftp_slot_path}" -K - >/dev/null 2>&1 || true
				else
					printf 'url = "%s"\n' "$cfg_root_url" | "$CURL_BIN" -4 -g -I -sS --connect-timeout 5 -m 10 -Q "-DELE ${_ftp_slot_path}/${ftp_tmp_rel}" -Q "-RMD ${_ftp_slot_path}" -K - >/dev/null 2>&1 || true
				fi
			}
			# Create target FTP directory hierarchy without requiring directory LIST permission (-Q MKD fallback before -l)
			local _fmk_rc=0 _f_seg="" _f_acc=""
			if [ -n "$ftp_rel_dir" ]; then
				local _old_ifs="$IFS"
				IFS='/'
				for _f_seg in $ftp_rel_dir; do
					[ -n "$_f_seg" ] || continue
					_f_acc="${_f_acc:+${_f_acc}/}${_f_seg}"
					if [ -n "$nas_auth" ]; then
						printf 'url = "%s"\nuser = "%s"\n' "$cfg_root_url" "$cfg_auth" | "$CURL_BIN" -4 -g -sS --connect-timeout 8 -m 15 -Q "-MKD ${_f_acc}" -I -K - >/dev/null 2>&1 || true
					else
						printf 'url = "%s"\n' "$cfg_root_url" | "$CURL_BIN" -4 -g -sS --connect-timeout 8 -m 15 -Q "-MKD ${_f_acc}" -I -K - >/dev/null 2>&1 || true
					fi
				done
				IFS="$_old_ifs"
			fi
			if [ -n "$nas_auth" ]; then
				printf 'url = "%s"\nuser = "%s"\n' "$cfg_dir_url" "$cfg_auth" | "$CURL_BIN" -4 -g -I -sS --ftp-create-dirs --connect-timeout 8 -m 15 -K - >/dev/null 2>&1 || _fmk_rc=$?
			else
				printf 'url = "%s"\n' "$cfg_dir_url" | "$CURL_BIN" -4 -g -I -sS --ftp-create-dirs --connect-timeout 8 -m 15 -K - >/dev/null 2>&1 || _fmk_rc=$?
			fi
			case "$_fmk_rc" in
				6|7|28) logger -t cctv_bot "⚠️ Kết nối NAS FTP thất bại (rc=${_fmk_rc}) cho ${safe_cam}"; return 1 ;;
			esac
			# Idempotent retry check against existing objects/slots matching clip_sha in target dir
			local _flist="" _fcand=""
			if [ -n "$nas_auth" ]; then
				_flist=$(printf 'url = "%s"\nuser = "%s"\n' "$cfg_dir_url" "$cfg_auth" | "$CURL_BIN" -4 -g -l -sS --connect-timeout 6 -m 12 -K - 2>/dev/null || true)
			else
				_flist=$(printf 'url = "%s"\n' "$cfg_dir_url" | "$CURL_BIN" -4 -g -l -sS --connect-timeout 6 -m 12 -K - 2>/dev/null || true)
			fi
			for _fcand in $_flist; do
				_fcand="${_fcand##*/}"
				_fcand=$(printf '%s' "$_fcand" | tr -d '\r\n')
				case "$_fcand" in
					*_"${clip_sha}".mkv|*_"${clip_sha}"_*.mkv)
						local _cfg_cand=""
						_cfg_cand=$(curl_cfg_escape "${ftp_dir_url}${_fcand}")
						if _ftp_verify_url "$_cfg_cand"; then
							logger -t cctv_bot "✅ Đã xác minh đối tượng FTP trùng khớp SHA-256 (${safe_cam}): $(redact_nas_uri "${ftp_dir_url}${_fcand}")"
							return 0
						fi
						;;
					*_"${clip_sha}"|*_"${clip_sha}"_*)
						local _cfg_cand=""
						_cfg_cand=$(curl_cfg_escape "${ftp_dir_url}${_fcand}/${arch_fn}")
						if _ftp_verify_url "$_cfg_cand"; then
							logger -t cctv_bot "✅ Đã xác minh đối tượng FTP trùng khớp SHA-256 (${safe_cam}): $(redact_nas_uri "${ftp_dir_url}${_fcand}/${arch_fn}")"
							return 0
						fi
						;;
				esac
			done
			# P1-06: Pre-flight existence probe — FAIL CLOSED on timeout/connect/auth/unknown errors; ONLY proceed when confirmed absent (curl 19/78)!
			if [ -n "$nas_auth" ]; then
				_fhead=$(printf 'url = "%s"\nuser = "%s"\n' "$cfg_url" "$cfg_auth" | "$CURL_BIN" -4 -g -sS -I --connect-timeout 8 -m 15 -K - 2>/dev/null) || _fh_rc=$?
			else
				_fhead=$(printf 'url = "%s"\n' "$cfg_url" | "$CURL_BIN" -4 -g -sS -I --connect-timeout 8 -m 15 -K - 2>/dev/null) || _fh_rc=$?
			fi
			if [ "$_fh_rc" -eq 0 ]; then
				if _ftp_verify_url "$cfg_url"; then
					logger -t cctv_bot "✅ Đã xác minh đối tượng FTP trùng khớp SHA-256 (${safe_cam}): $(redact_nas_uri "$ftp_url")"
					return 0
				fi
				logger -t cctv_bot "⚠️ Từ chối ghi đè đối tượng FTP khác nội dung đã tồn tại (${safe_cam}): $(redact_nas_uri "$ftp_url")"
				return 1
			elif [ "$_fh_rc" -ne 19 ] && [ "$_fh_rc" -ne 78 ]; then
				logger -t cctv_bot "⚠️ Kiểm tra tồn tại FTP thất bại (rc=${_fh_rc}) cho ${safe_cam} — hủy STOR để tránh ghi đè!"
				return 1
			fi
			# Atomically claim exclusive upload directory via FTP MKD in exact target path before uploading & renaming (no other writer can pre-populate inside $_ftp_slot_path)!
			local _ftp_slot_ok=0
			if [ -n "$nas_auth" ]; then
				printf 'url = "%s"\nuser = "%s"\n' "$cfg_root_url" "$cfg_auth" | "$CURL_BIN" -4 -g -I -fsS --connect-timeout 8 -m 15 -Q "MKD ${_ftp_slot_path}" -K - >/dev/null 2>&1 && _ftp_slot_ok=1
			else
				printf 'url = "%s"\n' "$cfg_root_url" | "$CURL_BIN" -4 -g -I -fsS --connect-timeout 8 -m 15 -Q "MKD ${_ftp_slot_path}" -K - >/dev/null 2>&1 && _ftp_slot_ok=1
			fi
			if [ "$_ftp_slot_ok" = "1" ]; then
				local _ftp_put_ok=0
				if [ -n "$nas_auth" ]; then
					printf 'url = "%s"\nuser = "%s"\n' "$cfg_tmp_url" "$cfg_auth" | "$CURL_BIN" -4 -g -fsS --ftp-create-dirs --connect-timeout 10 -m 120 -K - -T "$video_file" >/dev/null 2>&1 && _ftp_put_ok=1
				else
					printf 'url = "%s"\n' "$cfg_tmp_url" | "$CURL_BIN" -4 -g -fsS --ftp-create-dirs --connect-timeout 10 -m 120 -K - -T "$video_file" >/dev/null 2>&1 && _ftp_put_ok=1
				fi
				if [ "$_ftp_put_ok" = "1" ]; then
					local _rn_ok=0
					if [ -n "$nas_auth" ]; then
						printf 'url = "%s"\nuser = "%s"\n' "$cfg_root_url" "$cfg_auth" | "$CURL_BIN" -4 -g -I -fsS --connect-timeout 8 -m 15 -Q "RNFR ${_ftp_slot_path}/${ftp_tmp_rel}" -Q "RNTO ${_ftp_slot_path}/${arch_fn}" -K - >/dev/null 2>&1 && _rn_ok=1
					else
						printf 'url = "%s"\n' "$cfg_root_url" | "$CURL_BIN" -4 -g -I -fsS --connect-timeout 8 -m 15 -Q "RNFR ${_ftp_slot_path}/${ftp_tmp_rel}" -Q "RNTO ${_ftp_slot_path}/${arch_fn}" -K - >/dev/null 2>&1 && _rn_ok=1
					fi
					if [ "$_rn_ok" = "1" ] && _ftp_verify_url "$cfg_pub_url"; then
						logger -t cctv_bot "✅ Đã lưu & xác minh SHA-256 NAS Wi-Fi/FTP (${safe_cam}): $(redact_nas_uri "$ftp_pub_url")"
						return 0
					fi
				fi
			fi
			_ftp_cleanup_tmp
			logger -t cctv_bot "⚠️ Lỗi đẩy NAS FTP (${nas_disp}) cho ${safe_cam}"
			return 1
			;;
		http://*|https://*)
			case "$nas_path" in
				*\?*|*\#*)
					logger -t cctv_bot "⚠️ Từ chối WebDAV URL chứa tham số truy vấn/fragment (${nas_disp}) cho ${safe_cam}"
					return 1
					;;
			esac
			local dav_url="${nas_path%/}/${safe_cam}_${day_dir}_${arch_fn}"
			local cfg_url cfg_auth http_code="" curl_rc=0 _dh_code=""
			cfg_url=$(curl_cfg_escape "$dav_url")
			cfg_auth=$(curl_cfg_escape "$nas_auth")
			# Pre-flight HEAD check (protects against WebDAV servers that ignore If-None-Match: *)
			if [ -n "$nas_auth" ]; then
				_dh_code=$(printf 'url = "%s"\nuser = "%s"\n' "$cfg_url" "$cfg_auth" | "$CURL_BIN" -4 -g -sS -I --connect-timeout 8 -m 15 -o /dev/null -w '%{http_code}' -K - 2>/dev/null || true)
			else
				_dh_code=$(printf 'url = "%s"\n' "$cfg_url" | "$CURL_BIN" -4 -g -sS -I --connect-timeout 8 -m 15 -o /dev/null -w '%{http_code}' -K - 2>/dev/null || true)
			fi
			if [ "$_dh_code" = "200" ]; then
				if webdav_verify_remote_sha256 "$cfg_url" "$nas_auth" "$cfg_auth" "$local_sz" "$clip_sha"; then
					logger -t cctv_bot "✅ Đã xác minh đối tượng WebDAV trùng khớp SHA-256 (${safe_cam}): $(redact_nas_uri "$dav_url")"
					return 0
				fi
				logger -t cctv_bot "⚠️ Từ chối ghi đè đối tượng WebDAV khác nội dung đã tồn tại (${safe_cam}): $(redact_nas_uri "$dav_url")"
				return 1
			fi
			# Atomic no-overwrite PUT using If-None-Match: * — require EXPLICIT HTTP 201/204, or verify SHA-256 on 200/412!
			if [ -n "$nas_auth" ]; then
				http_code=$(printf 'url = "%s"\nuser = "%s"\n' "$cfg_url" "$cfg_auth" | "$CURL_BIN" -4 -g -sS --connect-timeout 10 -m 120 -H "If-None-Match: *" -o /dev/null -w '%{http_code}' -K - -T "$video_file" 2>/dev/null) || curl_rc=$?
			else
				http_code=$(printf 'url = "%s"\n' "$cfg_url" | "$CURL_BIN" -4 -g -sS --connect-timeout 10 -m 120 -H "If-None-Match: *" -o /dev/null -w '%{http_code}' -K - -T "$video_file" 2>/dev/null) || curl_rc=$?
			fi
			case "${curl_rc}:${http_code}" in
				0:201|0:204)
					logger -t cctv_bot "✅ Đã lưu NAS WebDAV (${safe_cam}, HTTP ${http_code}): $(redact_nas_uri "$dav_url")"
					return 0
					;;
				0:200|0:412)
					if webdav_verify_remote_sha256 "$cfg_url" "$nas_auth" "$cfg_auth" "$local_sz" "$clip_sha"; then
						logger -t cctv_bot "✅ Đã lưu & xác minh SHA-256 NAS WebDAV (${safe_cam}, HTTP ${http_code}): $(redact_nas_uri "$dav_url")"
						return 0
					fi
					logger -t cctv_bot "⚠️ WebDAV trả về HTTP ${http_code} nhưng xác minh toàn vẹn SHA-256 trên đích thất bại (${nas_disp}) cho ${safe_cam} — giữ lại clip cục bộ!"
					return 1
					;;
			esac
			logger -t cctv_bot "⚠️ Lỗi đẩy NAS WebDAV (${nas_disp}, rc=${curl_rc}, HTTP ${http_code:-000}) cho ${safe_cam}"
			return 1
			;;
		*:*)
			RCLONE_RESOLVED_BIN=""
			RCLONE_RESOLVED_CFG=""
			_resolve_rclone_bin_and_cfg
			rc_bin="$RCLONE_RESOLVED_BIN"
			local rc_cfg="$RCLONE_RESOLVED_CFG"
			local dst_rc="${nas_path%/}/${safe_cam}/${day_dir}/${arch_fn}"
			local _rc_copy_ok=0
			if [ -n "$rc_bin" ]; then
				if [ -n "$rc_cfg" ]; then
					timeout -k 5 180 "$rc_bin" --config "$rc_cfg" copyto --ignore-existing --transfers 1 "$video_file" "$dst_rc" </dev/null >/dev/null 2>&1 8>&- 9>&- && _rc_copy_ok=1
				else
					timeout -k 5 180 "$rc_bin" copyto --ignore-existing --transfers 1 "$video_file" "$dst_rc" </dev/null >/dev/null 2>&1 8>&- 9>&- && _rc_copy_ok=1
				fi
			fi
			if [ "$_rc_copy_ok" = "1" ]; then
				# Verify remote content matches clip_sha (catches existing colliding object skipped by --ignore-existing AND verifies idempotent retries!)
				local _rc_ok=0 _rc_h="" _rc_cat_sha="" _rc_vrc="" _rc_max=$(( ${local_sz:-0} + 1 ))
				if [ -n "$rc_cfg" ]; then
					_rc_h=$(timeout -k 5 60 "$rc_bin" --config "$rc_cfg" sha256sum "$dst_rc" </dev/null 2>/dev/null | awk '{print $1; exit}' || true)
				else
					_rc_h=$(timeout -k 5 60 "$rc_bin" sha256sum "$dst_rc" </dev/null 2>/dev/null | awk '{print $1; exit}' || true)
				fi
				if [ -n "$_rc_h" ] && [ "$_rc_h" = "$clip_sha" ]; then
					_rc_ok=1
				else
					_rc_vrc=$(mktemp /tmp/.cctv_rcvrc.XXXXXX 2>/dev/null || true)
					if [ -n "$_rc_vrc" ]; then
						if [ -n "$rc_cfg" ]; then
							_rc_cat_sha=$( ( timeout -k 5 120 "$rc_bin" --config "$rc_cfg" cat "$dst_rc" </dev/null 2>/dev/null 8>&- 9>&-; printf '%d' $? > "$_rc_vrc" ) | head -c "$_rc_max" | sha256sum 2>/dev/null | awk '{print $1}' )
						else
							_rc_cat_sha=$( ( timeout -k 5 120 "$rc_bin" cat "$dst_rc" </dev/null 2>/dev/null 8>&- 9>&-; printf '%d' $? > "$_rc_vrc" ) | head -c "$_rc_max" | sha256sum 2>/dev/null | awk '{print $1}' )
						fi
						if [ "$(cat "$_rc_vrc" 2>/dev/null || echo 1)" = "0" ] && [ -n "$_rc_cat_sha" ] && [ "$_rc_cat_sha" = "$clip_sha" ]; then
							_rc_ok=1
						fi
						rm -f "$_rc_vrc" 2>/dev/null || true
					fi
				fi
				if [ "$_rc_ok" = "1" ]; then
					logger -t cctv_bot "✅ Đã đồng bộ & xác minh SHA-256 NAS rclone (${safe_cam}): ${nas_disp}/${safe_cam}/${day_dir}/${arch_fn}"
					return 0
				fi
				logger -t cctv_bot "⚠️ Từ chối xác nhận rclone NAS vì đối tượng đích khác SHA-256 (${nas_disp}) cho ${safe_cam}"
				return 1
			fi
			logger -t cctv_bot "⚠️ Lỗi rclone NAS (${nas_disp}) cho ${safe_cam}"
			return 1
			;;
	esac
	return 1
}

clip_key_for_path() {
	local p="$1" rp="" k=""
	rp=$(readlink -f "$p" 2>/dev/null || printf '%s' "$p")
	k=$(printf '%s' "$rp" | md5sum 2>/dev/null | awk '{print $1}')
	[ -n "$k" ] || k=$(basename "$rp" | tr -cd 'A-Za-z0-9._-')
	printf '%s' "$k"
}

ensure_clip_lock_dir() {
	local d="${LOCK_DIR}/cctv_clips"
	mkdir -p "$LOCK_DIR" 2>/dev/null || return 1
	[ ! -L "$d" ] || return 1
	if [ ! -d "$d" ]; then
		(umask 077; mkdir -p -m 0700 "$d") 2>/dev/null || return 1
	fi
	[ -d "$d" ] && [ ! -L "$d" ] || return 1
	chmod 0700 "$d" 2>/dev/null || return 1
	return 0
}

sweep_legacy_and_stale_clip_locks() {
	rm -f "${LOCK_DIR}"/cctv_clip_b_*.lock 2>/dev/null || true
	local d="${LOCK_DIR}/cctv_clips" cf="" ckey="" slk=""
	[ -d "$d" ] && [ ! -L "$d" ] || return 0
	for cf in $(find "$d" -maxdepth 1 -type f -name 'claim_*.lock' -mmin +30 2>/dev/null || true); do
		[ -f "$cf" ] && [ ! -L "$cf" ] || continue
		ckey="${cf##*/claim_}"
		ckey="${ckey%.lock}"
		slk=$(clip_lock_for_key "$ckey") || continue
		(
			lock_clip_stripe_wait 7 || exit 0
			[ -f "$cf" ] && [ ! -L "$cf" ] || exit 0
			if ( flock -x -n 9 2>/dev/null ) 9<"$cf"; then
				rm -f "$cf" 2>/dev/null || true
			fi
		) 7>"$slk"
	done
}

lock_clip_stripe_wait() {
	local fd="$1" tries=40
	while ! flock -x -n "$fd" 2>/dev/null; do
		tries=$((tries - 1))
		[ "$tries" -le 0 ] && return 1
		usleep 50000 2>/dev/null || sleep 1
	done
	return 0
}

clip_lock_for_key() {
	local k="$1" b=""
	b=$(printf '%s' "$k" | cut -c1-2 | tr 'A-F' 'a-f')
	case "$b" in [0-9a-f][0-9a-f]) ;; *) b="00" ;; esac
	ensure_clip_lock_dir >/dev/null 2>&1 || return 1
	printf '%s/cctv_clips/b_%s.lock' "$LOCK_DIR" "$b"
}

clip_claim_for_key() {
	local k="$1" sk=""
	sk=$(printf '%s' "$k" | tr -cd 'A-Za-z0-9._-')
	[ -n "$sk" ] || return 1
	ensure_clip_lock_dir >/dev/null 2>&1 || return 1
	printf '%s/cctv_clips/claim_%s.lock' "$LOCK_DIR" "$sk"
}

cache_root_for_clip() {
	local p="$1"
	case "$p" in
		/mnt/*)
			dirname "$(dirname "$p")"
			;;
		*)
			printf '/tmp'
			;;
	esac
}

receipt_dir_for_clip() {
	local p="$1" croot="" d=""
	croot=$(cache_root_for_clip "$p")
	case "$p" in
		/mnt/*)
			d="${croot}/.cctv_receipts"
			;;
		*)
			local _clip_croot="" _cm=""
			_clip_croot=$(dirname "$(dirname "$p")")
			if [ -L "$_clip_croot" ]; then
				return 1
			fi
			if [ -d "$_clip_croot" ]; then
				_cm=$(stat -c '%a' "$_clip_croot" 2>/dev/null || true)
				_mode_reject_gw_ww "$_cm" "$_clip_croot" || return 1
			fi
			d="/tmp/.cctv_receipts"
			;;
	esac
	validate_receipt_paths "$d" "$croot" || return 1
	printf '%s' "$d"
}

# Include canonical resolved clip path + byte size + content digest so two distinct clips (even equal-size in different /tmp roots) NEVER share a receipt!
clip_receipt_id() {
	local clip="$1" rp="" sz="" sha=""
	rp=$(readlink -f "$clip" 2>/dev/null || printf '%s' "$clip")
	sz=$(wc -c < "$clip" 2>/dev/null | tr -dc '0-9')
	[ -f "$clip" ] && sha=$(head -c 65536 "$clip" 2>/dev/null | sha256sum 2>/dev/null | awk '{print $1}')
	printf '%s|%s|%s' "$rp" "${sz:-0}" "${sha:-0}" | md5sum 2>/dev/null | awk '{print $1}'
}

receipt_file_for_dest() {
	local clip="$1" kind="$2" dest_id="$3" rdir="" cid="" dh=""
	rdir=$(receipt_dir_for_clip "$clip") || return 1
	[ -n "$rdir" ] || return 1
	cid=$(clip_receipt_id "$clip")
	dh=$(printf '%s|%s' "$kind" "$dest_id" | md5sum 2>/dev/null | awk '{print $1}')
	printf '%s/%s_%s_%s.done' "$rdir" "$kind" "$cid" "$dh"
}

receipt_is_valid() {
	local rcpt="$1" clip="$2" rdir="" croot="" rname="" fname="" _prc=0
	[ -n "$rcpt" ] && [ -f "$rcpt" ] && [ ! -L "$rcpt" ] || return 1
	rdir=$(dirname "$rcpt")
	croot=$(cache_root_for_clip "$clip")
	rname=$(basename "$rdir")
	fname=$(basename "$rcpt")
	validate_receipt_paths "$rdir" "$croot" || return 1
	_receipt_op_pinned check "$croot" "$rname" "$fname" || _prc=$?
	if [ "$_prc" -eq 42 ]; then
		[ ! -L "$rcpt" ] && [ -f "$rcpt" ] && grep -qx 'done' "$rcpt" 2>/dev/null && grep -qx 'ancestors_fsynced=1' "$rcpt" 2>/dev/null
		return $?
	fi
	return "$_prc"
}

# Unified receipt cleanup handling ALL deployed formats (current digest, Round 5 full-path+size, and legacy relative-path)!
compute_all_clip_receipt_ids() {
	local clip="$1" pre_sz="${2:-}" pre_sha="${3:-}" pre_rp="${4:-}" rp="" sz="" sha="" rel=""
	if [ -n "$pre_rp" ]; then
		rp="$pre_rp"
	else
		rp=$(readlink -f "$clip" 2>/dev/null || printf '%s' "$clip")
	fi
	if [ -n "$pre_sz" ]; then
		sz="$pre_sz"
	else
		sz=$(wc -c < "$clip" 2>/dev/null | tr -dc '0-9')
	fi
	if [ -n "$pre_sha" ]; then
		sha="$pre_sha"
	elif [ -f "$clip" ]; then
		sha=$(head -c 65536 "$clip" 2>/dev/null | sha256sum 2>/dev/null | awk '{print $1}')
	fi
	rel="$(basename "$(dirname "$clip")")/$(basename "$clip")"
	RCPT_ID_CUR=$(printf '%s|%s|%s' "$rp" "${sz:-0}" "${sha:-0}" | md5sum 2>/dev/null | awk '{print $1}')
	RCPT_ID_R5=$(printf '%s|%s' "$rp" "${sz:-0}" | md5sum 2>/dev/null | awk '{print $1}')
	RCPT_ID_LEG=$(printf '%s|%s' "$rel" "${sz:-0}" | md5sum 2>/dev/null | awk '{print $1}')
}

remove_clip_receipts_by_ids() {
	local rdir="$1" ckey="$2" id1="$3" id2="$4" id3="$5" extra1="${6:-}" extra2="${7:-}" _ids="" _croot="" _rname="" _prc=0 _fail=0
	_ids="${id1},${id2},${id3}"
	if [ -n "$rdir" ] && [ -e "$rdir" ] && [ ! -L "$rdir" ]; then
		_croot=$(dirname "$rdir")
		_rname=$(basename "$rdir")
		_receipt_op_pinned purge_ids "$_croot" "$_rname" "$_ids" "$extra1" "$extra2" || _prc=$?
		if [ "$_prc" -eq 42 ] && [ -d "$rdir" ] && [ ! -L "$rdir" ]; then
			[ -n "$extra1" ] && [ ! -L "$extra1" ] && rm -f "$extra1" 2>/dev/null || true
			[ -n "$extra2" ] && [ ! -L "$extra2" ] && rm -f "$extra2" 2>/dev/null || true
			for _id in "$id1" "$id2" "$id3"; do
				[ -n "$_id" ] || continue
				rm -f "${rdir}"/*_"${_id}"_*.done 2>/dev/null || true
			done
		elif [ "$_prc" -ne 0 ]; then
			_fail=1
		fi
	fi
	if [ -e "/tmp/.cctv_receipts" ] && [ ! -L "/tmp/.cctv_receipts" ]; then
		_prc=0
		_receipt_op_pinned purge_ids /tmp .cctv_receipts "$_ids" || _prc=$?
		if [ "$_prc" -eq 42 ] && [ -d "/tmp/.cctv_receipts" ] && [ ! -L "/tmp/.cctv_receipts" ]; then
			for _id in "$id1" "$id2" "$id3"; do
				[ -n "$_id" ] || continue
				rm -f "/tmp/.cctv_receipts"/*_"${_id}"_*.done 2>/dev/null || true
			done
		elif [ "$_prc" -ne 0 ]; then
			_fail=1
		fi
	fi
	[ -n "$ckey" ] && rm -f "/tmp/.cctv_nas_done_${ckey}" "/tmp/.cctv_tg_done_${ckey}" "/tmp/.nvr_retry_${ckey}" 2>/dev/null || true
	return "$_fail"
}

# Verify clip is truly absent AFTER rm -f AND sync clip parent directory BEFORE retiring receipts; propagate failure if unlink/sync failed (N19, P2-11)!
cleanup_all_clip_receipts() {
	local clip="$1" extra1="${2:-}" extra2="${3:-}" rdir="" ckey="" cdir="" croot=""
	rdir=$(receipt_dir_for_clip "$clip" 2>/dev/null || true)
	ckey=$(clip_key_for_path "$clip")
	cdir=$(dirname "$clip")
	croot=$(cache_root_for_clip "$clip")
	compute_all_clip_receipt_ids "$clip"
	rm -f "$clip" "${cdir}/.$(basename "$clip").id" 2>/dev/null || true
	if [ -e "$clip" ]; then
		logger -t cctv_bot "⚠️ Không thể xóa tệp clip ${clip} — giữ nguyên biên nhận để tránh gửi trùng!"
		return 1
	fi
	if [ -d "$cdir" ] && [ -d "$croot" ] && ! sync_dir_ancestors_strict "$cdir" "$croot"; then
		logger -t cctv_bot "⚠️ Không thể đồng bộ thư mục cha sau khi xóa ${clip} — giữ nguyên biên nhận!"
		return 1
	fi
	if ! remove_clip_receipts_by_ids "$rdir" "$ckey" "$RCPT_ID_CUR" "$RCPT_ID_R5" "$RCPT_ID_LEG" "$extra1" "$extra2"; then
		return 1
	fi
	return 0
}

# Quarantine clip and retire receipts keyed to its ORIGINAL path AFTER syncing directory durability (N19, P2-01)!
quarantine_clip_and_clean_receipts() {
	local cam_id="$1" clip="$2" q_dir="" rdir="" ckey="" cdir="" croot="" q_base=""
	rdir=$(receipt_dir_for_clip "$clip" 2>/dev/null || true)
	ckey=$(clip_key_for_path "$clip")
	cdir=$(dirname "$clip")
	croot=$(cache_root_for_clip "$clip")
	q_base=$(basename "$clip")
	compute_all_clip_receipt_ids "$clip"
	q_dir="$(dirname "$(dirname "$clip")")/.quarantine/${cam_id}"
	if mkdir -p "$q_dir" 2>/dev/null && mv -f "$clip" "${q_dir}/${q_base}" 2>/dev/null && [ ! -e "$clip" ]; then
		[ -f "${cdir}/.${q_base}.id" ] && [ ! -L "${cdir}/.${q_base}.id" ] && mv -f "${cdir}/.${q_base}.id" "${q_dir}/.${q_base}.id" 2>/dev/null || rm -f "${cdir}/.${q_base}.id" 2>/dev/null || true
		[ -d "$q_dir" ] && sync_path_strict "$q_dir" 2>/dev/null || true
		if [ -d "$cdir" ] && [ -d "$croot" ] && ! sync_dir_ancestors_strict "$cdir" "$croot"; then
			return 1
		fi
		remove_clip_receipts_by_ids "$rdir" "$ckey" "$RCPT_ID_CUR" "$RCPT_ID_R5" "$RCPT_ID_LEG"
		return 0
	fi
	return 1
}

_has_live_vault_revoking_flag() {
	local rdir="${DOANDUY_RUN_DIR:-/var/run/doanduy}" _f="" _pid=""
	for _f in "${rdir}"/vault_revoking.*; do
		[ -e "$_f" ] || continue
		_pid="${_f##*.}"
		case "$_pid" in
			''|*[!0-9]*) return 0 ;;
			*)
				if kill -0 "$_pid" 2>/dev/null; then
					return 0
				fi
				;;
		esac
	done
	return 1
}

_proc_st_after_rparen() {
	local _p="$1"
	[ -r "/proc/${_p}/stat" ] || return 1
	sed 's/^.*)[[:space:]]*//' "/proc/${_p}/stat" 2>/dev/null | awk '{if (NF < 20 || $1 == "Z" || $20 !~ /^[0-9]+$/) exit 1; printf "%s", $20}'
}

_collect_tagged_tree_pids() {
	local root="$1" tag="${2:-}" tree_pids="" pdir="" p="" st=""
	[ -n "$root" ] && tree_pids=$(awk -v root="$root" '
		FNR==1 {
			rp = index($0, ") ")
			if (rp > 0) {
				pid = substr($0, 1, index($0, " ") - 1)
				rest = substr($0, rp + 2)
				split(rest, f, " ")
				pp[pid] = f[2]
				all[pid] = 1
			}
		}
		END {
			mark[root] = 1
			changed = 1
			while (changed) {
				changed = 0
				for (p in all) {
					if (!(p in mark) && (pp[p] in mark)) {
						mark[p] = 1
						changed = 1
					}
				}
			}
			for (p in mark) print p
		}
	' /proc/[0-9]*/stat 2>/dev/null || true)
	for p in $tree_pids; do
		st=$(_proc_st_after_rparen "$p" 2>/dev/null || true)
		[ -n "$st" ] && printf '%s:%s\n' "$p" "$st"
	done
	if [ -n "$tag" ]; then
		for pdir in /proc/[0-9]*; do
			p="${pdir#/proc/}"
			[ "$p" = "$$" ] && continue
			[ -r "${pdir}/environ" ] || continue
			if tr '\000' '\n' < "${pdir}/environ" 2>/dev/null | grep -Fqx "_DD_CCTV_UP_TAG=${tag}"; then
				st=$(_proc_st_after_rparen "$p" 2>/dev/null || true)
				[ -n "$st" ] && printf '%s:%s\n' "$p" "$st"
			fi
		done
	fi
}

_kill_proc_tree() {
	local root="$1" sig="${2:-TERM}" tag="${3:-}" tracked="${4:-}" cur="" merged="" pair="" p="" st="" cur_st=""
	cur=$(_collect_tagged_tree_pids "$root" "$tag")
	merged=$(printf '%s\n%s\n' "$tracked" "$cur" | awk 'NF && !seen[$0]++')
	for pair in $merged; do
		p="${pair%%:*}"
		st="${pair#*:}"
		cur_st=$(_proc_st_after_rparen "$p" 2>/dev/null || true)
		[ -n "$cur_st" ] && [ "$cur_st" = "$st" ] && kill -"$sig" "$p" 2>/dev/null || true
	done
	printf '%s' "$merged"
}

_run_abortable_under_vault_revoking() {
	local _child="" _rc=0 _vtag="" _vrnd="" _tracked="" _pair="" _p="" _st="" _cst="" _alive=0 _kw=0
	if [ -r /dev/urandom ] && command -v hexdump >/dev/null 2>&1; then
		_vrnd=$(hexdump -n 6 -e '6/1 "%02x"' /dev/urandom 2>/dev/null || true)
	fi
	[ -n "$_vrnd" ] || _vrnd="$(date +%s 2>/dev/null || echo 0)_$$"
	_vtag="dd_vup_${$}_${_vrnd}"
	_DD_CCTV_UP_TAG="$_vtag"
	export _DD_CCTV_UP_TAG
	"$@" 6>&- &
	_child=$!
	unset _DD_CCTV_UP_TAG
	while kill -0 "$_child" 2>/dev/null; do
		if _has_live_vault_revoking_flag; then
			_tracked=$(_kill_proc_tree "$_child" TERM "$_vtag" "$_tracked")
			usleep 200000 2>/dev/null || sleep 1
			_tracked=$(_kill_proc_tree "$_child" KILL "$_vtag" "$_tracked")
			_kw=0
			while :; do
				_alive=0
				_tracked=$(printf '%s\n%s\n' "$_tracked" "$(_collect_tagged_tree_pids "$_child" "$_vtag")" | awk 'NF && !seen[$0]++')
				for _pair in $_tracked; do
					_p="${_pair%%:*}"
					_st="${_pair#*:}"
					_cst=$(_proc_st_after_rparen "$_p" 2>/dev/null || true)
					if [ -n "$_cst" ] && [ "$_cst" = "$_st" ]; then
						kill -KILL "$_p" 2>/dev/null || true
						_alive=1
					fi
				done
				[ "$_alive" -eq 0 ] && break
				_kw=$((_kw + 1))
				if [ "$_kw" -eq 75 ]; then
					logger -t cctv_bot "⚠️ Uploader bị kẹt D-state khi thu hồi Vault — giữ khóa cho tới khi tiến trình con kết thúc hẳn!"
				fi
				usleep 200000 2>/dev/null || sleep 1
			done
			wait "$_child" 2>/dev/null || true
			return 125
		fi
		usleep 200000 2>/dev/null || sleep 1
	done
	wait "$_child" 2>/dev/null || _rc=$?
	return "$_rc"
}

# N05 + R8-02 + P1-14/P1-19: Re-read committed camera + cctv_bot + Vault snapshot under VAULT_LOCK right BEFORE unlinking clip!
# ANY single field mismatch OR UNRESOLVED/MISMATCH NAS fingerprint aborts cleanup!
verify_token_and_cleanup_under_vault_lock() {
	local cam_id="$1" video_file="$2" nas_done_flag="$3" tg_done_flag="$4"
	local tok_sec="$5" tok_mac="$6" tok_rtsp_h="$7" tok_ip="$8"
	local tok_ptg="$9" tok_tg_h="${10}" tok_tg_cid="${11}" tok_nas_id="${12}" tok_nas_fp="${13}"
	local vlock="${CCTV_VAULT_LOCK:-${LOCK_DIR}/doanduy_vault.lock}" _lock_held=0 _own_lock=0 _vrc=0 _clean_rc=1
	if [ "${_LIVE_VAULT_LOCK_HELD:-0}" = "1" ]; then
		_lock_held=1
	elif command -v flock >/dev/null 2>&1; then
		mkdir -p "$(dirname "$vlock")" 2>/dev/null || true
		if ! { command exec 6>>"$vlock"; } 2>/dev/null; then
			logger -t cctv_bot "⚠️ Không mở được khóa Vault trước khi dọn clip ${video_file} — giữ lại clip!"
			return 1
		fi
		local _vl=0
		while ! flock -s -n 6 2>/dev/null; do
			_vl=$((_vl + 1))
			if [ "$_vl" -ge 5 ]; then
				{ command exec 6>&-; } 2>/dev/null || true
				logger -t cctv_bot "⚠️ Khóa Vault bận trước khi dọn clip ${video_file} — giữ lại clip!"
				return 1
			fi
			sleep 1
		done
		_lock_held=1
		_own_lock=1
	fi
	_resolve_cam_dispatch_snapshot_locked "$cam_id" || _vrc=$?
	if [ "$_vrc" -ne 0 ] || [ "$SNAP_STATUS" != "OK" ]; then
		[ "$_own_lock" = "1" ] && { command exec 6>&-; } 2>/dev/null || true
		logger -t cctv_bot "⚠️ Hủy xóa clip ${video_file}: trạng thái bản chụp cuối = ${SNAP_STATUS} (${SNAP_ERR_REASON})"
		return 1
	fi
	if [ "$SNAP_NAS_STATUS" = "MISMATCH" ] || [ "$SNAP_NAS_FP" = "UNRESOLVED" ] || [ "$tok_nas_fp" = "UNRESOLVED" ] || \
	   [ "$SNAP_NAS_FP" = "MISMATCH" ] || [ "$tok_nas_fp" = "MISMATCH" ]; then
		[ "$_own_lock" = "1" ] && { command exec 6>&-; } 2>/dev/null || true
		logger -t cctv_bot "⚠️ Hủy xóa clip ${video_file}: đích NAS chưa phân giải/không khớp (${SNAP_NAS_STATUS}/${SNAP_NAS_FP}) — giữ clip an toàn!"
		return 1
	fi
	if [ "$SNAP_CAM_SEC" != "$tok_sec" ] || \
	   [ "$SNAP_CAM_MAC_LC" != "$tok_mac" ] || \
	   [ "$SNAP_RTSP_HASH" != "$tok_rtsp_h" ] || \
	   [ "$SNAP_CAM_IP" != "$tok_ip" ] || \
	   [ "$SNAP_PUSH_TG" != "$tok_ptg" ] || \
	   [ "$SNAP_TG_TOKEN_HASH" != "$tok_tg_h" ] || \
	   [ "$SNAP_TG_CHAT_ID" != "$tok_tg_cid" ] || \
	   [ "$SNAP_NAS_ID" != "$tok_nas_id" ] || \
	   [ "$SNAP_NAS_FP" != "$tok_nas_fp" ]; then
		[ "$_own_lock" = "1" ] && { command exec 6>&-; } 2>/dev/null || true
		logger -t cctv_bot "⚠️ Hủy xóa clip ${video_file}: phát hiện thay đổi cấu hình/định tuyến camera ${cam_id} trong phiên tải — giữ clip để đồng bộ lại!"
		return 1
	fi
	cleanup_all_clip_receipts "$video_file" "$nas_done_flag" "$tg_done_flag" && _clean_rc=0 || _clean_rc=1
	[ "$_own_lock" = "1" ] && { command exec 6>&-; } 2>/dev/null || true
	return "$_clean_rc"
}

list_failed_clips_oldest_first() {
	local vdir="$1" _f="" _ts=""
	find "$vdir" -maxdepth 1 -type f -name "Clip_*.mkv" 2>/dev/null | while IFS= read -r _f; do
		[ -f "$_f" ] || continue
		_ts=$(stat -c '%Y' "$_f" 2>/dev/null || date -r "$_f" '+%s' 2>/dev/null || echo 0)
		case "$_ts" in ''|*[!0-9]*) _ts=0 ;; esac
		printf '%s\t%s\n' "$_ts" "$_f"
	done | sort -n -k1,1 | cut -f2-
}

enforce_failed_cache_cap() {
	local video_dir="$1" active_clip="$2" max_files=3 cnt=0 cand="" active_rp="" cand_rp="" ckey="" clock="" deleted=0 flist=""
	case "$video_dir" in
		/mnt/*) max_files=24 ;;
		/tmp/*) max_files=3 ;;
	esac
	[ -n "$active_clip" ] && active_rp=$(readlink -f "$active_clip" 2>/dev/null || printf '%s' "$active_clip")
	cnt=$(find "$video_dir" -maxdepth 1 -type f -name "Clip_*.mkv" 2>/dev/null | wc -l | tr -dc '0-9')
	while [ "${cnt:-0}" -gt "$max_files" ]; do
		deleted=0
		flist=$(list_failed_clips_oldest_first "$video_dir")
		[ -n "$flist" ] || break
		while IFS= read -r cand; do
			[ -n "$cand" ] && [ -f "$cand" ] || continue
			cand_rp=$(readlink -f "$cand" 2>/dev/null || printf '%s' "$cand")
			[ -n "$active_rp" ] && [ "$cand_rp" = "$active_rp" ] && continue
			ckey=$(clip_key_for_path "$cand")
			clock=$(clip_lock_for_key "$ckey") || continue
			_cclaim=$(clip_claim_for_key "$ckey") || continue
			if (
				lock_clip_stripe_wait 7 || exit 75
				if [ -f "$_cclaim" ]; then
					if [ -L "$_cclaim" ] || ! ( flock -x -n 8 2>/dev/null ) 8<"$_cclaim"; then
						exit 75
					fi
					rm -f "$_cclaim" 2>/dev/null || true
				fi
				[ -f "$cand" ] || exit 1
				cleanup_all_clip_receipts "$cand"
				exit $?
			) 7>"$clock"; then
				logger -t cctv_bot "⚠️ Giới hạn cache lỗi: xóa clip chưa gửi xong cũ nhất $cand"
				deleted=1
				break
			fi
		done <<EOF_EF
$flist
EOF_EF
		[ "$deleted" -eq 1 ] || break
		cnt=$(find "$video_dir" -maxdepth 1 -type f -name "Clip_*.mkv" 2>/dev/null | wc -l | tr -dc '0-9')
	done
}

dispatch_video_internal() {
	local cam_id="$1"
	local video_file="$2"
	local custom_caption="$3"

	[ ! -f "$video_file" ] && return 1
	local f_size_bytes=$(wc -c < "$video_file" 2>/dev/null || echo "0")
	if [ "$f_size_bytes" -le 4096 ]; then
		logger -t cctv_bot "Video file $video_file is too small (${f_size_bytes}B). Removing."
		rm -f "$video_file" "$(dirname "$video_file")/.$(basename "$video_file").id" 2>/dev/null
		return 1
	fi

	# Hold VAULT_LOCK (LOCK_SH) continuously across snapshot + abortable NAS/Telegram uploads + cleanup,
	# releasing immediately within <=200ms whenever vault_revoking.* signals an incoming Vault edit (P1-14)!
	local _LIVE_VAULT_LOCK_HELD=0
	local _vlock="${CCTV_VAULT_LOCK:-${LOCK_DIR}/doanduy_vault.lock}"
	_disp_ret() {
		local _rc="$1"
		[ "$_LIVE_VAULT_LOCK_HELD" = "1" ] && { command exec 6>&-; } 2>/dev/null || true
		_LIVE_VAULT_LOCK_HELD=0
		return "$_rc"
	}
	if command -v flock >/dev/null 2>&1; then
		mkdir -p "$(dirname "$_vlock")" 2>/dev/null || true
		if ! { command exec 6>>"$_vlock"; } 2>/dev/null; then
			logger -t cctv_bot "⚠️ Không mở được khóa Vault khi gửi ${video_file} — giữ clip an toàn!"
			enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
			return 1
		fi
		local _vl=0
		while ! flock -s -n 6 2>/dev/null; do
			_vl=$((_vl + 1))
			if [ "$_vl" -ge 5 ]; then
				{ command exec 6>&-; } 2>/dev/null || true
				logger -t cctv_bot "⚠️ Khóa Vault bận khi bắt đầu gửi ${video_file} — hoãn thử lại!"
				enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
				return 1
			fi
			sleep 1
		done
		_LIVE_VAULT_LOCK_HELD=1
	fi
	if _has_live_vault_revoking_flag; then
		logger -t cctv_bot "⚠️ Kho Key đang cập nhật/thu hồi quyền — hoãn gửi ${video_file}!"
		enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
		_disp_ret 1; return $?
	fi

	local clip_key
	clip_key=$(clip_key_for_path "$video_file")
	local _s_rc=0
	_resolve_cam_dispatch_snapshot_locked "$cam_id" || _s_rc=$?
	if [ "$SNAP_STATUS" = "SNAPSHOT_ERR" ] || [ "$_s_rc" -eq 1 ]; then
		logger -t cctv_bot "⚠️ Không đọc được bản chụp cấu hình đồng bộ cho ${cam_id} (${SNAP_ERR_REASON}) — giữ clip để thử lại!"
		enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
		_disp_ret 1; return $?
	fi
	if [ "$SNAP_STATUS" = "DELETED" ] || [ "$_s_rc" -eq 2 ]; then
		logger -t cctv_bot "⚠️ Camera ${cam_id} đã bị xóa khỏi UCI — cách ly clip ${video_file} để không gửi nhầm qua Telegram mặc định!"
		if quarantine_clip_and_clean_receipts "$cam_id" "$video_file"; then
			_disp_ret 2; return $?
		fi
		_disp_ret 3; return $?
	fi

	# P1-15 + R10: Require non-symlink regular .id sidecar & verify recording-time identity BEFORE trusting replacement section's routes!
	local _id_side="$(dirname "$video_file")/.$(basename "$video_file").id"
	if [ -L "$_id_side" ] || [ ! -f "$_id_side" ]; then
		logger -t cctv_bot "⚠️ Clip ${video_file} thiếu tệp định danh .id hợp lệ (hoặc là symlink) — cách ly an toàn để không gửi nhầm kênh!"
		if quarantine_clip_and_clean_receipts "$cam_id" "$video_file"; then
			_disp_ret 2; return $?
		fi
		_disp_ret 3; return $?
	fi
	local _rec_sec="" _rec_mac="" _rec_ip="" _rec_rh="" _has_sec=0 _has_mac=0 _has_ip=0 _has_rh=0
	grep -q '^REC_CAM_SEC=' "$_id_side" 2>/dev/null && _has_sec=1
	grep -q '^REC_CAM_MAC=' "$_id_side" 2>/dev/null && _has_mac=1
	grep -q '^REC_CAM_IP=' "$_id_side" 2>/dev/null && _has_ip=1
	grep -q '^REC_RTSP_HASH=' "$_id_side" 2>/dev/null && _has_rh=1
	_rec_sec=$(awk -F= '$1=="REC_CAM_SEC"{sub(/^[^=]*=/,""); print; exit}' "$_id_side" 2>/dev/null | tr -d '\r')
	_rec_mac=$(awk -F= '$1=="REC_CAM_MAC"{sub(/^[^=]*=/,""); print; exit}' "$_id_side" 2>/dev/null | tr -d '\r' | tr 'A-Z' 'a-z')
	_rec_ip=$(awk -F= '$1=="REC_CAM_IP"{sub(/^[^=]*=/,""); print; exit}' "$_id_side" 2>/dev/null | tr -d '\r')
	_rec_rh=$(awk -F= '$1=="REC_RTSP_HASH"{sub(/^[^=]*=/,""); print; exit}' "$_id_side" 2>/dev/null | tr -d '\r')
	if [ "$_has_sec" != "1" ] || [ "$_has_mac" != "1" ] || [ "$_has_ip" != "1" ] || [ "$_has_rh" != "1" ] || \
	   [ -z "$_rec_sec" ] || [ -z "$_rec_rh" ] || [ "$_rec_sec" != "$SNAP_CAM_SEC" ] || \
	   [ "$_rec_mac" != "$SNAP_CAM_MAC_LC" ] || \
	   { [ -z "$_rec_mac" ] && { [ "$_rec_ip" != "$SNAP_CAM_IP" ] || [ "$_rec_rh" != "$SNAP_RTSP_HASH" ]; }; }; then
		logger -t cctv_bot "⚠️ Clip ${video_file} thuộc thiết bị cũ (${_rec_sec}/${_rec_mac}) không khớp cấu hình hiện tại của ${cam_id} — cách ly để không gửi nhầm kênh!"
		if quarantine_clip_and_clean_receipts "$cam_id" "$video_file"; then
			_disp_ret 2; return $?
		fi
		_disp_ret 3; return $?
	fi

	local nas_path="$SNAP_NAS_PATH"
	local nas_id="$SNAP_NAS_ID"
	local nas_auth="$SNAP_NAS_AUTH"
	local nas_fp="$SNAP_NAS_FP"
	local push_tg="$SNAP_PUSH_TG"
	local b_token="$SNAP_TG_TOKEN"
	local c_id="$SNAP_TG_CHAT_ID"
	local tg_unresolved="$SNAP_TG_UNRESOLVED"
	local cam_name="$SNAP_CAM_NAME"

	# Complete delivery attempt token captured from initial committed snapshot (N05, R8-02)
	local tok_cam_sec="$SNAP_CAM_SEC"
	local tok_cam_mac_lc="$SNAP_CAM_MAC_LC"
	local tok_rtsp_hash="$SNAP_RTSP_HASH"
	local tok_cam_ip="$SNAP_CAM_IP"
	local tok_push_tg="$SNAP_PUSH_TG"
	local tok_tg_tok_hash="$SNAP_TG_TOKEN_HASH"
	local tok_tg_cid="$SNAP_TG_CHAT_ID"
	local tok_nas_id="$SNAP_NAS_ID"
	local tok_nas_fp="$SNAP_NAS_FP"
	local rcpt_croot=""
	rcpt_croot=$(cache_root_for_clip "$video_file")

	local nas_done_flag=""
	local nas_ok=0
	if [ "$SNAP_NAS_STATUS" = "MISMATCH" ]; then
		logger -t cctv_bot "⚠️ Từ chối gửi NAS cho ${cam_id}: không khớp giữa nas_id (${nas_id}) và đích ($(redact_nas_uri "$nas_path")) trong bản chụp Vault — giữ clip an toàn!"
		[ -z "$nas_path" ] && nas_path="__NAS_MISMATCH__"
	elif [ "$SNAP_NAS_STATUS" = "OK" ] && [ -n "$nas_path" ]; then
		# P1-19: If rclone backend identity is UNRESOLVED, NEVER reuse or write a cached NAS receipt!
		if [ "$nas_fp" != "UNRESOLVED" ]; then
			nas_done_flag=$(receipt_file_for_dest "$video_file" "nas" "${nas_fp:-${nas_id}|${nas_path}}" 2>/dev/null || true)
		fi
		if [ -n "$nas_done_flag" ] && receipt_is_valid "$nas_done_flag" "$video_file"; then
			nas_ok=1
		else
			local _nrc=0
			_run_abortable_under_vault_revoking archive_to_nas "$cam_id" "$video_file" "$nas_path" "$nas_auth" "$nas_id" "1" || _nrc=$?
			if [ "$_nrc" -eq 0 ]; then
				nas_ok=1
			elif [ "$_nrc" -eq 125 ]; then
				logger -t cctv_bot "⚠️ Hủy tải NAS cho ${cam_id} do Kho Key đang thay đổi quyền — giữ clip thử lại sau!"
				enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
				_disp_ret 1; return $?
			else
				sleep 2
				_nrc=0
				_run_abortable_under_vault_revoking archive_to_nas "$cam_id" "$video_file" "$nas_path" "$nas_auth" "$nas_id" "1" || _nrc=$?
				[ "$_nrc" -eq 0 ] && nas_ok=1
				if [ "$_nrc" -eq 125 ]; then
					logger -t cctv_bot "⚠️ Hủy tải NAS cho ${cam_id} do Kho Key đang thay đổi quyền — giữ clip thử lại sau!"
					enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
					_disp_ret 1; return $?
				fi
			fi
			if [ "$nas_ok" = "1" ] && [ -n "$nas_done_flag" ]; then
				if ! publish_receipt_durable "$nas_done_flag" "$rcpt_croot"; then
					logger -t cctv_bot "⚠️ Không thể đồng bộ bền vững biên nhận NAS cho ${cam_id}"
				fi
			fi
		fi
	fi

	# N05 + R8-02: Re-verify full committed camera + cctv_bot snapshot while STILL under VAULT_LOCK right BEFORE Telegram upload / NAS-only cleanup!
	local _rv_rc=0
	_resolve_cam_dispatch_snapshot_locked "$cam_id" || _rv_rc=$?
	if [ "$SNAP_STATUS" = "DELETED" ] || [ "$_rv_rc" -eq 2 ]; then
		logger -t cctv_bot "⚠️ Camera ${cam_id} vừa bị xóa — cách ly clip ${video_file} và hủy gửi!"
		if quarantine_clip_and_clean_receipts "$cam_id" "$video_file"; then
			_disp_ret 2; return $?
		fi
		_disp_ret 3; return $?
	elif [ "$SNAP_STATUS" = "SNAPSHOT_ERR" ] || [ "$_rv_rc" -eq 1 ]; then
		logger -t cctv_bot "⚠️ Không thể xác nhận lại cấu hình camera ${cam_id} (${SNAP_ERR_REASON}) — giữ clip để thử lại!"
		enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
		_disp_ret 1; return $?
	fi
	# Any single field mismatch in camera identity invalidates attempt (NEVER require both IP AND RTSP to differ when MAC is absent!)
	if [ "$SNAP_CAM_SEC" != "$tok_cam_sec" ] || [ "$SNAP_CAM_MAC_LC" != "$tok_cam_mac_lc" ] || \
	   { [ -z "$tok_cam_mac_lc" ] && { [ "$SNAP_CAM_IP" != "$tok_cam_ip" ] || [ "$SNAP_RTSP_HASH" != "$tok_rtsp_hash" ]; }; }; then
		logger -t cctv_bot "⚠️ Camera ${cam_id} đã bị thay thế thiết bị — cách ly clip cũ ${video_file}!"
		if quarantine_clip_and_clean_receipts "$cam_id" "$video_file"; then
			_disp_ret 2; return $?
		fi
		_disp_ret 3; return $?
	fi
	if [ "$SNAP_CAM_IP" != "$tok_cam_ip" ] || [ "$SNAP_RTSP_HASH" != "$tok_rtsp_hash" ]; then
		logger -t cctv_bot "⚠️ Cấu hình IP/RTSP của ${cam_id} đã thay đổi trong lúc xử lý — hoãn và định tuyến lại!"
		enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
		_disp_ret 1; return $?
	fi
	# R8-02: If NAS binding or fingerprint changed during upload, invalidate old NAS upload and re-route safely!
	if [ "$SNAP_NAS_ID" != "$tok_nas_id" ] || [ "$SNAP_NAS_FP" != "$tok_nas_fp" ] || \
	   { [ -n "$SNAP_NAS_PATH" ] && [ "$SNAP_NAS_STATUS" != "OK" ]; }; then
		logger -t cctv_bot "⚠️ Đích NAS của ${cam_id} đã thay đổi trong phiên tải — hủy xác nhận NAS cũ và định tuyến lại!"
		nas_ok=0
		nas_done_flag=""
		nas_path="$SNAP_NAS_PATH"
		nas_id="$SNAP_NAS_ID"
		nas_auth="$SNAP_NAS_AUTH"
		nas_fp="$SNAP_NAS_FP"
		tok_nas_id="$SNAP_NAS_ID"
		tok_nas_fp="$SNAP_NAS_FP"
		if [ "$SNAP_NAS_STATUS" = "MISMATCH" ]; then
			[ -z "$nas_path" ] && nas_path="__NAS_MISMATCH__"
		elif [ "$SNAP_NAS_STATUS" = "OK" ] && [ -n "$nas_path" ]; then
			if [ "$nas_fp" != "UNRESOLVED" ]; then
				nas_done_flag=$(receipt_file_for_dest "$video_file" "nas" "${nas_fp:-${nas_id}|${nas_path}}" 2>/dev/null || true)
			fi
			if [ -n "$nas_done_flag" ] && receipt_is_valid "$nas_done_flag" "$video_file"; then
				nas_ok=1
			else
				local _nrc2=0
				_run_abortable_under_vault_revoking archive_to_nas "$cam_id" "$video_file" "$nas_path" "$nas_auth" "$nas_id" "1" || _nrc2=$?
				if [ "$_nrc2" -eq 0 ]; then
					nas_ok=1
				elif [ "$_nrc2" -eq 125 ]; then
					enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
					_disp_ret 1; return $?
				fi
				if [ "$nas_ok" = "1" ] && [ -n "$nas_done_flag" ]; then
					publish_receipt_durable "$nas_done_flag" "$rcpt_croot" || logger -t cctv_bot "⚠️ Không thể đồng bộ bền vững biên nhận NAS mới cho ${cam_id}"
				fi
			fi
		fi
	fi
	# Adopt FRESH authorized Telegram policy & destination (NEVER send to a revoked chat/bot!)
	push_tg="$SNAP_PUSH_TG"
	b_token="$SNAP_TG_TOKEN"
	c_id="$SNAP_TG_CHAT_ID"
	tg_unresolved="$SNAP_TG_UNRESOLVED"
	cam_name="$SNAP_CAM_NAME"
	tok_push_tg="$SNAP_PUSH_TG"
	tok_tg_tok_hash="$SNAP_TG_TOKEN_HASH"
	tok_tg_cid="$SNAP_TG_CHAT_ID"

	local tg_done_flag=""
	if [ -n "$b_token" ] && [ -n "$c_id" ]; then
		tg_done_flag=$(receipt_file_for_dest "$video_file" "tg" "${b_token}|${c_id}" 2>/dev/null || true)
	fi

	if [ "$push_tg" = "0" ]; then
		if [ -n "$nas_path" ] && [ "$nas_ok" = "1" ]; then
			if verify_token_and_cleanup_under_vault_lock "$cam_id" "$video_file" "$nas_done_flag" "$tg_done_flag" \
				"$tok_cam_sec" "$tok_cam_mac_lc" "$tok_rtsp_hash" "$tok_cam_ip" \
				"$tok_push_tg" "$tok_tg_tok_hash" "$tok_tg_cid" "$tok_nas_id" "$tok_nas_fp"; then
				logger -t cctv_bot "💾 Camera ${cam_id} chỉ lưu NAS xong, đã dọn cache tạm."
				_disp_ret 0; return $?
			fi
			enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
			_disp_ret 1; return $?
		fi
		logger -t cctv_bot "No NAS completed (push_tg=0) for $cam_id."
		enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
		_disp_ret 1; return $?
	fi

	# P1-07: When push_tg != 0, treat ANY unresolved required Telegram destination as RETRYABLE (NEVER delete clip even if NAS succeeded!)
	if [ -z "$b_token" ] || [ -z "$c_id" ] || [ "$tg_unresolved" = "1" ]; then
		logger -t cctv_bot "⚠️ Đích Telegram bắt buộc (push_tg=${push_tg}) chưa giải phân giải được cho ${cam_id} — giữ lại clip để thử lại!"
		enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
		_disp_ret 1; return $?
	fi

	local mb=$(( f_size_bytes / 1048576 ))
	local rem=$(( (f_size_bytes % 1048576) * 10 / 1048576 ))
	local f_size_disp="${mb}.${rem} MB"
	[ "$f_size_bytes" -lt 1048576 ] && f_size_disp="$(( f_size_bytes / 1024 )) KB"
	local time_str=$(date '+%H:%M:%S %d/%m/%Y')

	local cap="🎥 [${cam_name}] Clip 45MB / NVR Hoàn Tất
🕒 Thời gian: ${time_str}
📦 Dung lượng: ${f_size_disp}"
	[ "$nas_ok" = "1" ] && cap="${cap}
💾 NAS: Đã sao lưu ($(redact_nas_uri "$nas_path"))"
	[ -n "$custom_caption" ] && cap="$custom_caption"

	local tg_ok=0 res=""
	if [ -n "$tg_done_flag" ] && receipt_is_valid "$tg_done_flag" "$video_file"; then
		tg_ok=1
	else
		logger -t cctv_bot "Uploading ${video_file} (${f_size_disp}) for ${cam_name} -> Telegram..."
		local safe_btok="" _mbim_pace="" _def_dev="" _tg_cfg="" _tg_res_f="" _old_umask="" _tg_trc=0 _tg_ul_lock="${LOCK_DIR}/cctv_tg_upload.lock" _tg_ul_held=0 _ul_wait=0
		if command -v flock >/dev/null 2>&1; then
			mkdir -p "$(dirname "$_tg_ul_lock")" 2>/dev/null || true
			if { command exec 7>>"$_tg_ul_lock"; } 2>/dev/null; then
				while ! flock -x -n 7 2>/dev/null; do
					if _has_live_vault_revoking_flag; then
						{ command exec 7>&-; } 2>/dev/null || true
						logger -t cctv_bot "⚠️ Hủy chờ upload Telegram cho ${cam_name} do Kho Key đang cập nhật quyền!"
						enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
						_disp_ret 1; return $?
					fi
					_ul_wait=$((_ul_wait + 1))
					if [ "$_ul_wait" -ge 180 ]; then
						{ command exec 7>&-; } 2>/dev/null || true
						logger -t cctv_bot "⚠️ Cổng upload Telegram bận quá 180s cho ${cam_name} — hoãn thử lại!"
						enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
						_disp_ret 1; return $?
					fi
					sleep 1
				done
				_tg_ul_held=1
			fi
		fi
		safe_btok=$(curl_cfg_escape "$b_token")
		_def_dev=$(ip -4 route get 149.154.167.220 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="dev") {print $(i+1); exit}}')
		case "$_def_dev" in
			wwan*|usb*|rmnet*|mhi*) _mbim_pace="--limit-rate ${CCTV_UPLOAD_LIMIT_RATE:-1500k}" ;;
		esac
		if [ -z "$_mbim_pace" ] && [ "$MAX_CONCURRENT_UPLOADS" -le 1 ]; then
			_mbim_pace="--limit-rate ${CCTV_UPLOAD_LIMIT_RATE:-4000k}"
		fi
		# Grok A2: Store Telegram bot token in a mode-0600 curl -K temp config file created under umask 077 and cleaned in trap!
		_old_umask=$(umask)
		umask 077
		_tg_cfg=$(mktemp /tmp/.cctv_curl_tg.XXXXXX 2>/dev/null || true)
		_tg_res_f=$(mktemp /tmp/.cctv_curl_res.XXXXXX 2>/dev/null || true)
		umask "$_old_umask"
		if [ -z "$_tg_cfg" ] || [ -L "$_tg_cfg" ] || [ ! -f "$_tg_cfg" ] || [ -z "$_tg_res_f" ] || [ -L "$_tg_res_f" ]; then
			[ "$_tg_ul_held" = "1" ] && { command exec 7>&-; } 2>/dev/null || true
			rm -f "$_tg_cfg" "$_tg_res_f" 2>/dev/null || true
			enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
			_disp_ret 1; return $?
		fi
		chmod 600 "$_tg_cfg" "$_tg_res_f" 2>/dev/null || { [ "$_tg_ul_held" = "1" ] && { command exec 7>&-; } 2>/dev/null || true; rm -f "$_tg_cfg" "$_tg_res_f" 2>/dev/null || true; enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"; _disp_ret 1; return $?; }
		_tg_cleanup_tmp() {
			rm -f "$_tg_cfg" "$_tg_res_f" 2>/dev/null || true
			[ "$_tg_ul_held" = "1" ] && { command exec 7>&-; } 2>/dev/null || true
			_tg_ul_held=0
		}
		printf 'url = "https://api.telegram.org/bot%s/sendVideo"\n' "$safe_btok" > "$_tg_cfg"
		_tg_do_post() {
			local _field="$1"
			printf '# %s\n' "$_field" | "$CURL_BIN" -sS --http1.1 --no-buffer --connect-timeout 15 --speed-limit 10240 --speed-time 30 -m 240 --retry 1 $_mbim_pace -K "$_tg_cfg" -K - \
				--form-string "chat_id=${c_id}" \
				-F "${_field}=@${video_file}" \
				--form-string "caption=${cap}" \
				--form-string "supports_streaming=true" > "$_tg_res_f" 2>&1
		}
		_tg_trc=0
		_run_abortable_under_vault_revoking _tg_do_post "video" || _tg_trc=$?
		res=$(cat "$_tg_res_f" 2>/dev/null || true)
		if [ "$_tg_trc" -eq 125 ]; then
			_tg_cleanup_tmp
			logger -t cctv_bot "⚠️ Hủy gửi Telegram cho ${cam_name} do Kho Key đang cập nhật quyền!"
			enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
			_disp_ret 1; return $?
		fi
		if ! echo "$res" | grep -q '"ok":true'; then
			logger -t cctv_bot "⚠️ sendVideo chưa nhận ok=true cho ${cam_name}, thử lại bằng sendDocument..."
			[ ! -L "$_tg_cfg" ] && printf 'url = "https://api.telegram.org/bot%s/sendDocument"\n' "$safe_btok" > "$_tg_cfg"
			_tg_trc=0
			_run_abortable_under_vault_revoking _tg_do_post "document" || _tg_trc=$?
			res=$(cat "$_tg_res_f" 2>/dev/null || true)
			if [ "$_tg_trc" -eq 125 ]; then
				_tg_cleanup_tmp
				logger -t cctv_bot "⚠️ Hủy gửi Telegram (sendDocument) cho ${cam_name} do Kho Key đang cập nhật quyền!"
				enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
				_disp_ret 1; return $?
			fi
		fi
		_tg_cleanup_tmp
		if echo "$res" | grep -q '"ok":true'; then
			tg_ok=1
			# N19 + Grok A3: Durably publish Telegram receipt (dirfd O_EXCL + fsync + rename + full ancestor fsync) and propagate failure!
			if [ -z "$tg_done_flag" ] || ! publish_receipt_durable "$tg_done_flag" "$rcpt_croot"; then
				logger -t cctv_bot "⚠️ Đã gửi Telegram thành công nhưng lỗi đồng bộ bền vững biên nhận ${tg_done_flag:-invalid_rdir} — giữ clip an toàn và báo lỗi!"
				enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
				_disp_ret 1; return $?
			fi
		fi
	fi

	if [ "$tg_ok" = "1" ]; then
		# N07: When required NAS delivery failed (unavailable or mismatch), NEVER delete the clip (even on /tmp)!
		# Preserve both clip and durable Telegram receipt under existing cache cap so the next NAS retry has the source clip!
		if [ -n "$nas_path" ] && [ "$nas_ok" != "1" ]; then
			logger -t cctv_bot "⚠️ Đã gửi Telegram xong nhưng lưu NAS thất bại — giữ clip và biên nhận Telegram dưới giới hạn cache để thử lại NAS!"
			enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
			_disp_ret 1; return $?
		fi
		if verify_token_and_cleanup_under_vault_lock "$cam_id" "$video_file" "$nas_done_flag" "$tg_done_flag" \
			"$tok_cam_sec" "$tok_cam_mac_lc" "$tok_rtsp_hash" "$tok_cam_ip" \
			"$tok_push_tg" "$tok_tg_tok_hash" "$tok_tg_cid" "$tok_nas_id" "$tok_nas_fp"; then
			logger -t cctv_bot "✅ Đã tải clip ${cam_name} hoàn tất! Xóa file tạm ngay."
			_disp_ret 0; return $?
		fi
		enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
		_disp_ret 1; return $?
	else
		local err_preview=$(echo "$res" | head -c 200)
		logger -t cctv_bot "⚠️ Lỗi tải video ${cam_name} lên Telegram: $err_preview"
		enforce_failed_cache_cap "$(dirname "$video_file")" "$video_file"
		_disp_ret 1; return $?
	fi
}

dispatch_video() {
	local cam_id="$1" video_file="$2" custom_caption="$3"
	[ -f "$video_file" ] || return 1
	ensure_clip_lock_dir || return 1
	sweep_legacy_and_stale_clip_locks
	local clip_key="" clip_lock="" clip_claim=""
	clip_key=$(clip_key_for_path "$video_file")
	[ -n "$clip_key" ] || return 1
	clip_lock=$(clip_lock_for_key "$clip_key") || return 1
	clip_claim=$(clip_claim_for_key "$clip_key") || return 1
	local max_slots="$MAX_CONCURRENT_UPLOADS"
	case "$max_slots" in ''|*[!0-9]*) max_slots=2 ;; esac
	[ "$max_slots" -lt 1 ] && max_slots=1
	local wait_lim="$SLOT_WAIT_SEC"
	case "$wait_lim" in ''|*[!0-9]*) wait_lim=30 ;; esac
	(
		# Serialize only the sub-millisecond per-clip claim open+flock under the 8-bit stripe lock,
		# then release the stripe lock immediately so 4 concurrent cameras never collide during 720s uploads!
		exec 7>"$clip_lock" || exit 75
		lock_clip_stripe_wait 7 || exit 75
		if [ -L "$clip_claim" ]; then
			{ command exec 7>&-; } 2>/dev/null || true
			exit 75
		fi
		exec 8>"$clip_claim" 2>/dev/null || { { command exec 7>&-; } 2>/dev/null || true; exit 75; }
		if ! flock -x -n 8 2>/dev/null; then
			{ command exec 8>&- 7>&-; } 2>/dev/null || true
			exit 75
		fi
		chmod 0600 "$clip_claim" 2>/dev/null || true
		{ command exec 7>&-; } 2>/dev/null || true

		_cleanup_clip_claim() {
			local _rc=$?
			trap - EXIT INT TERM
			if { command exec 7>"$clip_lock"; } 2>/dev/null; then
				lock_clip_stripe_wait 7 || true
				rm -f "$clip_claim" 2>/dev/null || true
				{ command exec 7>&-; } 2>/dev/null || true
			else
				rm -f "$clip_claim" 2>/dev/null || true
			fi
			{ command exec 8>&-; } 2>/dev/null || true
			exit "$_rc"
		}
		trap '_cleanup_clip_claim' EXIT INT TERM

		# Acquire any free bounded concurrency slot so one slow destination never stalls other clips
		_waited=0
		_got_slot=0
		while [ "$_got_slot" -eq 0 ]; do
			_s=1
			while [ "$_s" -le "$max_slots" ]; do
				exec 9>"${LOCK_DIR}/cctv_upload_slot_${_s}.lock"
				if flock -x -n 9 2>/dev/null; then
					_got_slot=1
					break
				fi
				{ command exec 9>&-; } 2>/dev/null || true
				_s=$((_s + 1))
			done
			[ "$_got_slot" -eq 1 ] && break
			_waited=$((_waited + 1))
			[ "$_waited" -ge "$wait_lim" ] && exit 75
			sleep 1
		done
		_d_rc=0
		dispatch_video_internal "$cam_id" "$video_file" "$custom_caption" || _d_rc=$?
		exit "$_d_rc"
	)
	return $?
}

case "$1" in
	dispatch_video) dispatch_video "$2" "$3" "$4" ;;
	cleanup_clip_receipts)
		# Shared receipt cleanup entry point (invoked by recorder under clip lock AFTER verifying clip absence/move; syncs clip parent dir first!)
		_cc_clip="$2" _cc_sz="${3:-}" _cc_sha="${4:-}" _cc_rp="${5:-}" _cc_rdir="" _cc_ckey="" _cc_cdir="" _cc_croot=""
		[ -n "$_cc_clip" ] || exit 1
		[ ! -e "$_cc_clip" ] || exit 1
		_cc_cdir=$(dirname "$_cc_clip")
		_cc_croot=$(cache_root_for_clip "$_cc_clip")
		[ -d "$_cc_cdir" ] && [ -d "$_cc_croot" ] && { sync_dir_ancestors_strict "$_cc_cdir" "$_cc_croot" || exit 1; }
		_cc_rdir=$(receipt_dir_for_clip "$_cc_clip" 2>/dev/null || true)
		_cc_ckey=$(clip_key_for_path "${_cc_rp:-$_cc_clip}")
		compute_all_clip_receipt_ids "$_cc_clip" "$_cc_sz" "$_cc_sha" "$_cc_rp"
		remove_clip_receipts_by_ids "$_cc_rdir" "$_cc_ckey" "$RCPT_ID_CUR" "$RCPT_ID_R5" "$RCPT_ID_LEG"
		;;
	start|restart|master)
		ensure_clip_lock_dir >/dev/null 2>&1 || true
		sweep_legacy_and_stale_clip_locks
		logger -t cctv_bot "CCTV Bot Dispatcher v8.5 is ready."
		;;
	*) [ -n "$1" ] && [ -f "$2" ] && dispatch_video "$1" "$2" "$3" ;;
esac
