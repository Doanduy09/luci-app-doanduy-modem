'use strict';
'require baseclass';
'require uci';

(function() {
	if (typeof window === 'undefined' || typeof document === 'undefined')
		return;
	if (!window.L || !L.env || !Array.isArray(L.env.requestpath) ||
	    L.env.requestpath.join('/') !== 'admin/network/network')
		return;
	if (window.__ddMeshIfacesCleanInstalled)
		return;
	window.__ddMeshIfacesCleanInstalled = true;

	var STYLE_ID = 'dd-mesh-ifaces-clean-style';
	var BAR_ID = 'dd-mesh-ifaces-toggle-bar';
	var ALWAYS_INTERNAL = {
		mesh_bh: true,
		mesh_uplink: true,
		mesh_join: true,
		r1backhaul: true,
		r1_mesh_rescue: true,
		mesh_donor_tun: true
	};
	var INTERNAL_PREFIX_RE = /^(?:mesh_donor_(?:tun|[0-9]+)|dd_dw_[A-Za-z0-9_.-]+|dd_l2_[A-Za-z0-9_.-]+|dd_bh_(?:tun|n[0-9]+)|dd_marp[0-9]+)$/;
	var INTERNAL_DEV_NAME_RE = /^(?:br-meshbh|br-r1back|dd_dw_[A-Za-z0-9_.-]+|dd_l2_[A-Za-z0-9_.-]+|dd_bh_tun|dd_bh_n[0-9]+|dd_marp[0-9]+)$/;
	var observer = null;
	var observedNode = null;
	var rafPending = false;
	var debugShowAll = false;
	var userExpanded = false;

	try {
		if (window.location && typeof window.location.search === 'string') {
			debugShowAll = /(?:^|[?&])show_mesh=1(?:&|$)/.test(window.location.search);
		}
	} catch (e) {
		debugShowAll = false;
	}

	function ensureStyle() {
		if (document.getElementById(STYLE_ID))
			return;
		var st = document.createElement('style');
		st.id = STYLE_ID;
		st.textContent =
			'.dd-mesh-collapsed .dd-mesh-internal-row{display:none !important;}' +
			'.dd-mesh-toggle-bar{display:flex;align-items:center;justify-content:space-between;gap:10px;flex-wrap:wrap;margin:8px 0;padding:8px 12px;border-radius:8px;border:1px solid rgba(59,130,246,0.28);background:rgba(59,130,246,0.08);font-size:13px;line-height:1.4;}' +
			'.dd-mesh-toggle-bar .dd-mesh-toggle-btn{margin:0;padding:4px 10px;cursor:pointer;}';
		document.head.appendChild(st);
	}

	function getLanIpPrefix() {
		var raw = uci.get('network', 'lan', 'ipaddr');
		if (Array.isArray(raw))
			raw = raw[0] || '';
		var ip = String(raw || '192.168.1.1').trim().split(/\s+/)[0].split('/')[0];
		var parts = ip.split('.');
		if (parts.length === 4 && parts.every(function(p) { return /^[0-9]+$/.test(p); }))
			return parts[0] + '.' + parts[1] + '.' + parts[2];
		return '192.168.1';
	}

	function isManagedLanRescue() {
		if (typeof uci === 'undefined' || !uci || typeof uci.get !== 'function')
			return false;
		if (!uci.get('network', 'lan_rescue'))
			return false;
		var proto = String(uci.get('network', 'lan_rescue', 'proto') || '');
		var dev = String(uci.get('network', 'lan_rescue', 'device') || '');
		var rawIp = uci.get('network', 'lan_rescue', 'ipaddr');
		if (Array.isArray(rawIp))
			rawIp = rawIp[0] || '';
		var ip = String(rawIp || '').trim().split(/\s+/)[0].split('/')[0];
		var nm = String(uci.get('network', 'lan_rescue', 'netmask') || '');
		var fl = String(uci.get('network', 'lan_rescue', 'force_link') || '');
		var gw = String(uci.get('network', 'lan_rescue', 'gateway') || '');
		var v6 = String(uci.get('network', 'lan_rescue', 'ip6assign') || '');
		if (proto !== 'static' || nm !== '255.255.255.0' || fl !== '1' || gw !== '' || v6 !== '')
			return false;
		var lanDev = String(uci.get('network', 'lan', 'device') || 'br-lan');
		if (dev !== 'br-lan' && dev !== lanDev)
			return false;
		var lanPfx = getLanIpPrefix();
		if (ip !== (lanPfx + '.254') && ip !== '192.168.1.254')
			return false;
		var marker = uci.get('doanduy_mesh', 'mesh', 'mesh_owned_lan_rescue');
		if (marker === '0')
			return false;
		if (marker === '1')
			return true;
		var enabled = String(uci.get('doanduy_mesh', 'mesh', 'enabled') || '');
		var history = String(uci.get('doanduy_mesh', 'mesh', 'pairing_history') || '');
		var wasRoot = String(uci.get('doanduy_mesh', 'mesh', 'was_root_master') || '');
		return (enabled === '1' || history === 'paired' || wasRoot === '1');
	}

	function isInternalSid(sid) {
		if (!sid)
			return false;
		if (ALWAYS_INTERNAL[sid] || INTERNAL_PREFIX_RE.test(sid))
			return true;
		if (sid === 'lan_rescue')
			return isManagedLanRescue();
		return false;
	}

	function isInternalDeviceRow(row) {
		var sid = row.getAttribute('data-sid') || '';
		if (!sid && row.id && row.id.indexOf('cbi-network-') === 0)
			sid = row.id.slice('cbi-network-'.length);
		var bareSid = sid.indexOf('dev:') === 0 ? sid.slice(4) : sid;
		if (sid === 'mesh_bh_dev' || sid === 'r1backhaul_dev' || sid === 'r1backdev' ||
		    INTERNAL_PREFIX_RE.test(bareSid) || INTERNAL_DEV_NAME_RE.test(bareSid))
			return true;
		if (sid && typeof uci !== 'undefined' && uci && typeof uci.get === 'function') {
			var devName = String(uci.get('network', sid, 'name') || '');
			if (INTERNAL_DEV_NAME_RE.test(devName))
				return true;
		}
		var nameCell = row.querySelector('.td[data-name="name"], .td[data-name="device"], td[data-name="name"], td[data-name="device"], .td:first-child, td:first-child');
		if (nameCell) {
			var txt = String(nameCell.textContent || '');
			if (/(?:^|[\s:(])(?:br-meshbh|br-r1back|dd_dw_[A-Za-z0-9_.-]+|dd_l2_[A-Za-z0-9_.-]+|dd_bh_tun|dd_bh_n[0-9]+|dd_marp[0-9]+)(?=$|[\s:),]|(?:\u0110\u00e3 k\u1ebft n\u1ed1i:|Connected:|Type:|Lo\u1ea1i:))/.test(txt))
				return true;
		}
		return false;
	}

	function findOverviewScope() {
		return document.querySelector('#cbi-network-interface, .cbi-section[data-section-id="interface"]');
	}

	function findTopLevelTable(scope) {
		if (!scope)
			return null;
		var tables = scope.querySelectorAll('.cbi-section-table');
		for (var i = 0; i < tables.length; i++) {
			var t = tables[i];
			if (t.closest('.cbi-modal, .modal, [role="dialog"]'))
				continue;
			return t;
		}
		return null;
	}

	function findOverviewContainer() {
		return findTopLevelTable(findOverviewScope());
	}

	function findDeviceScope() {
		return document.querySelector('#cbi-network-device, .cbi-section[data-section-id="device"]');
	}

	function findDeviceContainer() {
		return findTopLevelTable(findDeviceScope());
	}

	function findObserverRoot() {
		return document.getElementById('view') || document.getElementById('maincontent') || document.querySelector('.main-content') || findOverviewScope();
	}

	function setClassState(el, cls, want) {
		if (!el)
			return;
		var has = el.classList.contains(cls);
		if (want && !has)
			el.classList.add(cls);
		else if (!want && has)
			el.classList.remove(cls);
	}

	function hideInternalRows(container, matcher, expanded) {
		if (!container)
			return 0;
		var rows = container.querySelectorAll('tbody > .cbi-section-table-row, .cbi-section-table-row');
		var count = 0;
		for (var i = 0; i < rows.length; i++) {
			var row = rows[i];
			if (row.closest('.cbi-modal, .modal, [role="dialog"]'))
				continue;
			if (row.closest('.cbi-section-table') !== container)
				continue;
			var internal = matcher(row);
			setClassState(row, 'dd-mesh-internal-row', internal);
			if (internal)
				count++;
		}
		setClassState(container, 'dd-mesh-collapsed', !expanded && count > 0);
		return count;
	}

	function updateToggleBar(scope, ifaceContainer, totalHidden, expanded) {
		var bar = document.getElementById(BAR_ID);
		if (!scope || !ifaceContainer || totalHidden <= 0) {
			if (bar && bar.parentNode)
				bar.parentNode.removeChild(bar);
			return;
		}
		var stateKey = (expanded ? 'open' : 'closed') + ':' + String(totalHidden);
		if (!bar) {
			bar = document.createElement('div');
			bar.id = BAR_ID;
			bar.className = 'dd-mesh-toggle-bar';
			var msg = document.createElement('span');
			msg.className = 'dd-mesh-toggle-msg';
			var btn = document.createElement('button');
			btn.type = 'button';
			btn.className = 'btn cbi-button cbi-button-neutral dd-mesh-toggle-btn';
			btn.addEventListener('click', function(ev) {
				ev.preventDefault();
				if (debugShowAll) {
					debugShowAll = false;
					userExpanded = false;
				} else {
					userExpanded = !userExpanded;
				}
				applyHide();
			});
			bar.appendChild(msg);
			bar.appendChild(btn);
		}
		if (bar.parentNode !== ifaceContainer.parentNode || bar.nextSibling !== ifaceContainer)
			ifaceContainer.parentNode.insertBefore(bar, ifaceContainer);
		if (bar.getAttribute('data-state') !== stateKey) {
			bar.setAttribute('data-state', stateKey);
			var msgEl = bar.querySelector('.dd-mesh-toggle-msg');
			var btnEl = bar.querySelector('.dd-mesh-toggle-btn');
			if (msgEl) {
				msgEl.textContent = expanded
					? ('Đang hiển thị ' + totalHidden + ' giao diện nội bộ Auto-Mesh')
					: ('✨ Đã ẩn gọn ' + totalHidden + ' giao diện nội bộ Auto-Mesh');
			}
			if (btnEl)
				btnEl.textContent = expanded ? 'Thu gọn' : 'Hiện chi tiết';
		}
	}

	function applyHide() {
		rafPending = false;
		var obsRoot = findObserverRoot();
		if (obsRoot && observedNode !== obsRoot) {
			if (observer)
				observer.disconnect();
			observedNode = obsRoot;
			observer = new MutationObserver(function(mutations) {
				for (var i = 0; i < mutations.length; i++) {
					var target = mutations[i].target;
					if (target && target.nodeType === 1 && target.closest && target.closest('#' + BAR_ID))
						continue;
					scheduleApply();
					return;
				}
			});
			observer.observe(obsRoot, { childList: true, subtree: true });
		}
		var ifaceScope = findOverviewScope();
		var ifaceContainer = findOverviewContainer();
		var devContainer = findDeviceContainer();
		if (!ifaceContainer && !devContainer)
			return;
		ensureStyle();
		var expanded = userExpanded || debugShowAll;
		var hiddenIfaces = hideInternalRows(ifaceContainer, function(row) {
			return isInternalSid(row.getAttribute('data-sid') || '');
		}, expanded);
		var hiddenDevs = hideInternalRows(devContainer, isInternalDeviceRow, expanded);
		updateToggleBar(ifaceScope, ifaceContainer, hiddenIfaces + hiddenDevs, expanded);
	}

	function scheduleApply() {
		if (rafPending)
			return;
		rafPending = true;
		window.requestAnimationFrame(applyHide);
	}

	function boot() {
		try {
			if (typeof uci !== 'undefined' && uci && typeof uci.load === 'function') {
				Promise.all([
					Promise.resolve(uci.load('network')).catch(function() {}),
					Promise.resolve(uci.load('doanduy_mesh')).catch(function() {})
				]).then(scheduleApply).catch(function() {});
			}
		} catch (e) {}
		applyHide();
		var retries = 0;
		var timer = window.setInterval(function() {
			retries++;
			if (findOverviewContainer() || findDeviceContainer()) {
				applyHide();
				if (retries >= 5)
					window.clearInterval(timer);
			} else if (retries >= 25) {
				window.clearInterval(timer);
			}
		}, 400);
	}

	if (document.readyState === 'loading')
		document.addEventListener('DOMContentLoaded', boot);
	else
		boot();
})();

return baseclass.extend({});
