'use strict';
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

	var STORAGE_KEY = 'dd_mesh_ifaces_expanded';
	var STYLE_ID = 'dd-mesh-ifaces-clean-style';
	var BAR_ID = 'dd-mesh-ifaces-toggle-bar';
	var ALWAYS_INTERNAL = { mesh_bh: true, mesh_uplink: true, r1backhaul: true };
	var observer = null;
	var observedNode = null;
	var rafPending = false;
	var expanded = false;

	try {
		expanded = (window.sessionStorage.getItem(STORAGE_KEY) === '1');
	} catch (e) {
		expanded = false;
	}

	function ensureStyle() {
		if (document.getElementById(STYLE_ID))
			return;
		var st = document.createElement('style');
		st.id = STYLE_ID;
		st.textContent =
			'.dd-mesh-collapsed .dd-mesh-internal-row{display:none !important;}' +
			'#' + BAR_ID + '{display:flex;align-items:center;justify-content:flex-start;margin:0.5rem 0 0.25rem 0;}' +
			'#' + BAR_ID + ' button{font-size:0.85em;}';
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
		if (ALWAYS_INTERNAL[sid])
			return true;
		if (sid === 'lan_rescue')
			return isManagedLanRescue();
		return false;
	}

	function findOverviewScope() {
		return document.querySelector('#cbi-network-interface, .cbi-section[data-section-id="interface"]');
	}

	function findOverviewContainer() {
		var scope = findOverviewScope();
		return scope ? scope.querySelector('.cbi-section-table') : null;
	}

	function findObserverRoot() {
		return findOverviewScope() || document.getElementById('maincontent') || document.querySelector('.main-content');
	}

	function updateBar(container, count) {
		var bar = document.getElementById(BAR_ID);
		if (count <= 0) {
			if (bar && bar.parentNode)
				bar.parentNode.removeChild(bar);
			container.classList.remove('dd-mesh-collapsed');
			return;
		}
		if (!bar) {
			bar = document.createElement('div');
			bar.id = BAR_ID;
			var btn = document.createElement('button');
			btn.type = 'button';
			btn.className = 'btn cbi-button cbi-button-neutral';
			btn.addEventListener('click', function() {
				expanded = !expanded;
				try {
					window.sessionStorage.setItem(STORAGE_KEY, expanded ? '1' : '0');
				} catch (e) {}
				applyCollapse();
			});
			bar.appendChild(btn);
			if (container.parentNode)
				container.parentNode.insertBefore(bar, container.nextSibling);
		}
		var b = bar.firstChild;
		if (b) {
			var wantExpanded = expanded ? 'true' : 'false';
			var wantText = expanded
				? ('\u25BE \u1EA8n giao di\u1EC7n n\u1ED9i b\u1ED9 Auto-Mesh (' + count + ')')
				: ('\u25B8 Hi\u1EC7n giao di\u1EC7n n\u1ED9i b\u1ED9 Auto-Mesh (' + count + ')');
			if (b.getAttribute('aria-expanded') !== wantExpanded)
				b.setAttribute('aria-expanded', wantExpanded);
			if (b.textContent !== wantText)
				b.textContent = wantText;
		}
		if (expanded)
			container.classList.remove('dd-mesh-collapsed');
		else
			container.classList.add('dd-mesh-collapsed');
	}

	function applyCollapse() {
		rafPending = false;
		var obsRoot = findObserverRoot();
		if (obsRoot && observedNode !== obsRoot) {
			if (observer)
				observer.disconnect();
			observedNode = obsRoot;
			observer = new MutationObserver(scheduleApply);
			observer.observe(obsRoot, { childList: true, subtree: true });
		}
		var container = findOverviewContainer();
		if (!container)
			return;
		ensureStyle();
		var rows = container.querySelectorAll('.cbi-section-table-row[data-sid]');
		var count = 0;
		for (var i = 0; i < rows.length; i++) {
			var row = rows[i];
			var sid = row.getAttribute('data-sid') || '';
			if (isInternalSid(sid)) {
				row.classList.add('dd-mesh-internal-row');
				count++;
			} else {
				row.classList.remove('dd-mesh-internal-row');
			}
		}
		updateBar(container, count);
	}

	function scheduleApply() {
		if (rafPending)
			return;
		rafPending = true;
		window.requestAnimationFrame(applyCollapse);
	}

	function boot() {
		applyCollapse();
		var retries = 0;
		var timer = window.setInterval(function() {
			retries++;
			if (findOverviewContainer()) {
				applyCollapse();
				if (retries >= 3)
					window.clearInterval(timer);
			} else if (retries >= 20) {
				window.clearInterval(timer);
			}
		}, 400);
	}

	if (document.readyState === 'loading')
		document.addEventListener('DOMContentLoaded', boot);
	else
		boot();
})();
