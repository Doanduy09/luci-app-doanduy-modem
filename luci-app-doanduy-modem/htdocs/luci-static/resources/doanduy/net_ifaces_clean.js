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
	var ALWAYS_INTERNAL = {
		mesh_bh: true,
		mesh_uplink: true,
		mesh_join: true,
		r1backhaul: true,
		r1_mesh_rescue: true,
		mesh_donor_tun: true
	};
	var INTERNAL_PREFIX_RE = /^(?:mesh_donor_|dd_dw_|dd_l2_)[A-Za-z0-9_.-]+$/;
	var INTERNAL_DEV_NAME_RE = /^(?:br-meshbh|dd_dw_[A-Za-z0-9_.-]+|dd_l2_[A-Za-z0-9_.-]+)$/;
	var observer = null;
	var observedNode = null;
	var rafPending = false;
	var debugShowAll = false;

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
		st.textContent = '.dd-mesh-collapsed .dd-mesh-internal-row{display:none !important;}';
		document.head.appendChild(st);
	}

	function isManagedLanRescue() {
		if (typeof uci === 'undefined' || !uci || typeof uci.get !== 'function')
			return false;
		if (!uci.get('network', 'lan_rescue'))
			return false;
		var proto = String(uci.get('network', 'lan_rescue', 'proto') || '');
		var dev = String(uci.get('network', 'lan_rescue', 'device') || '');
		var ip = String(uci.get('network', 'lan_rescue', 'ipaddr') || '').split('/')[0];
		var nm = String(uci.get('network', 'lan_rescue', 'netmask') || '');
		var fl = String(uci.get('network', 'lan_rescue', 'force_link') || '');
		var gw = String(uci.get('network', 'lan_rescue', 'gateway') || '');
		var v6 = String(uci.get('network', 'lan_rescue', 'ip6assign') || '');
		if (proto !== 'static' || nm !== '255.255.255.0' || fl !== '1' || gw !== '' || v6 !== '')
			return false;
		var lanDev = String(uci.get('network', 'lan', 'device') || 'br-lan');
		if (dev !== 'br-lan' && dev !== lanDev)
			return false;
		if (uci.get('doanduy_mesh', 'mesh', 'mesh_owned_lan_rescue') === '1') {
			return /\.254$/.test(ip);
		}
		var lanIp = String(uci.get('network', 'lan', 'ipaddr') || '192.168.1.1').split('/')[0];
		var parts = lanIp.split('.');
		var pfx = (parts.length === 4) ? (parts[0] + '.' + parts[1] + '.' + parts[2]) : '192.168.1';
		return (ip === pfx + '.254' || ip === '192.168.1.254');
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
		if (sid === 'mesh_bh_dev' || INTERNAL_PREFIX_RE.test(sid))
			return true;
		if (sid && typeof uci !== 'undefined' && uci && typeof uci.get === 'function') {
			var devName = String(uci.get('network', sid, 'name') || '');
			if (INTERNAL_DEV_NAME_RE.test(devName))
				return true;
		}
		var nameCell = row.querySelector('.td[data-name="name"], .td[data-name="device"], td[data-name="name"], td[data-name="device"], .td:first-child, td:first-child');
		if (nameCell) {
			var txt = String(nameCell.textContent || '');
			if (/(?:^|[\s:(])(?:br-meshbh|dd_dw_[A-Za-z0-9_.-]+|dd_l2_[A-Za-z0-9_.-]+)(?:$|[\s:),])/.test(txt))
				return true;
		}
		return false;
	}

	function findOverviewScope() {
		return document.querySelector('#cbi-network-interface, .cbi-section[data-section-id="interface"]');
	}

	function findOverviewContainer() {
		var scope = findOverviewScope();
		return scope ? scope.querySelector('.cbi-section-table') : null;
	}

	function findDeviceScope() {
		return document.querySelector('#cbi-network-device, .cbi-section[data-section-id="device"]');
	}

	function findDeviceContainer() {
		var scope = findDeviceScope();
		return scope ? scope.querySelector('.cbi-section-table') : null;
	}

	function findObserverRoot() {
		return document.getElementById('maincontent') || document.querySelector('.main-content') || findOverviewScope();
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

	function hideInternalRows(container, matcher) {
		if (!container)
			return;
		var rows = container.querySelectorAll('.cbi-section-table-row');
		var count = 0;
		for (var i = 0; i < rows.length; i++) {
			var row = rows[i];
			var internal = matcher(row);
			setClassState(row, 'dd-mesh-internal-row', internal);
			if (internal)
				count++;
		}
		setClassState(container, 'dd-mesh-collapsed', !debugShowAll && count > 0);
	}

	function applyHide() {
		rafPending = false;
		var obsRoot = findObserverRoot();
		if (obsRoot && observedNode !== obsRoot) {
			if (observer)
				observer.disconnect();
			observedNode = obsRoot;
			observer = new MutationObserver(scheduleApply);
			observer.observe(obsRoot, { childList: true, subtree: true });
		}
		var ifaceContainer = findOverviewContainer();
		var devContainer = findDeviceContainer();
		if (!ifaceContainer && !devContainer)
			return;
		ensureStyle();
		hideInternalRows(ifaceContainer, function(row) {
			return isInternalSid(row.getAttribute('data-sid') || '');
		});
		hideInternalRows(devContainer, isInternalDeviceRow);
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
				Promise.resolve(uci.load('doanduy_mesh')).then(scheduleApply).catch(function() {});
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
