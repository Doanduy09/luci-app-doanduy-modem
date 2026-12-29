// [VERIFIED-GOLDEN: mesh-3d-hardware-view-r252 | 2026-12-30 | DO NOT MODIFY UNLESS TARGETED]
'use strict';
'require baseclass';
'require doanduy.mesh_router_matcher as matcher';
'require doanduy.mesh_cutout as cutout';

var MANIFEST_URL = '/luci-static/resources/doanduy/routers/manifest.json';
var SAFE_DATAURL_RX = /^data:image\/(webp|png);base64,[A-Za-z0-9+/=]+$/;
var SAFE_HTTP_URL_RX = /^https?:\/\/[0-9A-Za-z.:\[\]-]+$/;
var MAX_FLOOR_DEPTH = 6;
var MAX_CONCURRENT_LOADS = 3;

function ensureStyles() {
	if (typeof document === 'undefined' || !document.head) return;
	if (document.getElementById('dd-mesh-3d-css')) return;
	var st = document.createElement('style');
	st.id = 'dd-mesh-3d-css';
	st.textContent = [
		'.dd-m3d-root {',
		'  position: relative; width: 100%; border-radius: 16px; overflow: hidden;',
		'  background: radial-gradient(ellipse at 50% 8%, #1e293b 0%, #0f172a 55%, #020617 100%);',
		'  border: 1px solid rgba(56, 189, 248, 0.25); padding: 18px 16px 26px; box-sizing: border-box;',
		'  box-shadow: inset 0 1px 0 rgba(255,255,255,0.08), 0 18px 42px rgba(2, 6, 23, 0.35);',
		'  color: #e2e8f0; font-family: system-ui, -apple-system, sans-serif;',
		'}',
		'.dd-m3d-hud-bar {',
		'  display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px;',
		'  margin-bottom: 12px; position: relative; z-index: 6; font-size: 11.5px; color: #94a3b8;',
		'}',
		'.dd-m3d-legend { display: flex; flex-wrap: wrap; gap: 10px; align-items: center; }',
		'.dd-m3d-dot { display: inline-block; width: 8px; height: 8px; border-radius: 50%; margin-right: 4px; vertical-align: middle; }',
		'.dd-m3d-scroller { position: relative; width: 100%; overflow-x: auto; overflow-y: hidden; padding: 10px 0 8px; }',
		'.dd-m3d-scene { position: relative; min-width: 680px; width: 100%; padding: 8px 12px 12px; box-sizing: border-box; }',
		'.dd-m3d-canvas { position: absolute; left: 0; top: 0; width: 100%; height: 100%; pointer-events: none; z-index: 2; }',
		'.dd-m3d-floors { position: relative; z-index: 3; display: flex; flex-direction: column; gap: 46px; }',
		'.dd-m3d-floor { position: relative; padding: 20px 20px 22px; }',
		'.dd-m3d-slab {',
		'  position: absolute; left: 10px; right: 10px; top: 18px; bottom: 0; border-radius: 22px;',
		'  background: linear-gradient(155deg, rgba(30, 58, 138, 0.28) 0%, rgba(15, 23, 42, 0.56) 55%, rgba(8, 47, 73, 0.34) 100%);',
		'  border: 1px solid rgba(125, 211, 252, 0.24);',
		'  box-shadow: 0 18px 34px rgba(2, 6, 23, 0.45), inset 0 1px 0 rgba(255, 255, 255, 0.14);',
		'  transform: perspective(1200px) rotateX(16deg); transform-origin: center center;',
		'  pointer-events: none; z-index: 0;',
		'}',
		'.dd-m3d-floor.depth-0 .dd-m3d-slab { border-color: rgba(56, 189, 248, 0.42); background: linear-gradient(155deg, rgba(37, 99, 235, 0.26) 0%, rgba(15, 23, 42, 0.62) 60%, rgba(14, 116, 144, 0.24) 100%); }',
		'.dd-m3d-floor.depth-2 .dd-m3d-slab { border-color: rgba(167, 139, 250, 0.34); background: linear-gradient(155deg, rgba(76, 29, 149, 0.22) 0%, rgba(15, 23, 42, 0.6) 60%, rgba(15, 118, 110, 0.22) 100%); }',
		'.dd-m3d-floor-label {',
		'  position: absolute; left: 26px; top: -4px; z-index: 4; font-size: 10.5px; font-weight: 800;',
		'  letter-spacing: 0.7px; text-transform: uppercase; padding: 3px 10px; border-radius: 999px;',
		'  color: #e0f2fe; background: rgba(15, 23, 42, 0.88); border: 1px solid rgba(56, 189, 248, 0.35);',
		'}',
		'.dd-m3d-row {',
		'  position: relative; z-index: 3; display: flex; justify-content: space-evenly;',
		'  align-items: flex-start; gap: 18px; flex-wrap: nowrap; padding-top: 8px;',
		'}',
		'.dd-m3d-node {',
		'  position: relative; width: 196px; flex: 0 0 196px; display: flex; flex-direction: column;',
		'  align-items: center; text-align: center; transition: transform 0.2s ease;',
		'}',
		'.dd-m3d-node:hover { transform: translateY(-4px); }',
		'.dd-m3d-pedestal {',
		'  position: relative; width: 148px; height: 112px; display: flex; align-items: flex-end;',
		'  justify-content: center; margin-bottom: 6px;',
		'}',
		'.dd-m3d-ring {',
		'  position: absolute; left: 50%; bottom: 4px; width: 132px; height: 34px;',
		'  transform: translateX(-50%); border-radius: 50%;',
		'  border: 2px solid rgba(56, 189, 248, 0.82);',
		'  background: radial-gradient(ellipse at center, rgba(56, 189, 248, 0.28) 0%, rgba(14, 116, 144, 0.08) 65%, transparent 100%);',
		'  box-shadow: 0 0 18px rgba(56, 189, 248, 0.48), inset 0 0 12px rgba(125, 211, 252, 0.32);',
		'  pointer-events: none; z-index: 1;',
		'}',
		'.dd-m3d-node.is-relay .dd-m3d-ring { border-color: rgba(16, 185, 129, 0.85); background: radial-gradient(ellipse at center, rgba(16, 185, 129, 0.28) 0%, transparent 72%); box-shadow: 0 0 18px rgba(16, 185, 129, 0.45); }',
		'.dd-m3d-node.is-donor .dd-m3d-ring { border-color: rgba(192, 132, 252, 0.92); background: radial-gradient(ellipse at center, rgba(168, 85, 247, 0.34) 0%, transparent 74%); box-shadow: 0 0 22px rgba(168, 85, 247, 0.62); }',
		'.dd-m3d-node.is-warm .dd-m3d-ring { border-color: rgba(245, 158, 11, 0.92); box-shadow: 0 0 22px rgba(245, 158, 11, 0.65); }',
		'.dd-m3d-node.is-hot .dd-m3d-ring { border-color: rgba(239, 68, 68, 0.95); box-shadow: 0 0 24px rgba(239, 68, 68, 0.72); }',
		'.dd-m3d-node.is-offline .dd-m3d-ring { border-color: rgba(148, 163, 184, 0.55); box-shadow: none; }',
		'@keyframes ddM3dPulse {',
		'  0%   { transform: translateX(-50%) scale(0.86); opacity: 0.9; }',
		'  100% { transform: translateX(-50%) scale(1.42); opacity: 0; }',
		'}',
		'.dd-m3d-pulse {',
		'  position: absolute; left: 50%; bottom: 4px; width: 132px; height: 34px; border-radius: 50%;',
		'  border: 2px solid #38bdf8; pointer-events: none; animation: ddM3dPulse 1.8s infinite ease-out;',
		'}',
		'.dd-m3d-img {',
		'  position: relative; z-index: 3; max-width: 126px; max-height: 98px; width: auto; height: auto;',
		'  margin-bottom: 14px; object-fit: contain;',
		'  filter: drop-shadow(0 10px 14px rgba(2, 6, 23, 0.78));',
		'  transition: opacity 0.25s ease;',
		'}',
		'.dd-m3d-img-ph {',
		'  position: relative; z-index: 3; width: 88px; height: 64px; margin-bottom: 22px;',
		'  border-radius: 12px; border: 1px dashed rgba(148, 163, 184, 0.45);',
		'  display: flex; align-items: center; justify-content: center; font-size: 11px; color: #94a3b8;',
		'  background: rgba(15, 23, 42, 0.45);',
		'}',
		'.dd-m3d-card {',
		'  width: 100%; box-sizing: border-box; border-radius: 12px; padding: 8px 10px 9px;',
		'  background: rgba(15, 23, 42, 0.82); border: 1px solid rgba(148, 163, 184, 0.28);',
		'  box-shadow: 0 8px 20px rgba(2, 6, 23, 0.42); position: relative; z-index: 4;',
		'}',
		'.dd-m3d-node.is-main .dd-m3d-card { border-color: rgba(56, 189, 248, 0.55); }',
		'.dd-m3d-node.is-warm .dd-m3d-card { border-color: rgba(245, 158, 11, 0.62); }',
		'.dd-m3d-node.is-hot .dd-m3d-card { border-color: rgba(239, 68, 68, 0.72); }',
		'.dd-m3d-role {',
		'  display: inline-block; padding: 2px 9px; border-radius: 999px; font-size: 10px; font-weight: 900;',
		'  letter-spacing: 0.4px; color: #f8fafc; background: linear-gradient(135deg, #0e7490, #06b6d4);',
		'}',
		'.dd-m3d-node.is-main .dd-m3d-role { background: linear-gradient(135deg, #1d4ed8, #38bdf8); }',
		'.dd-m3d-node.is-donor .dd-m3d-role { background: linear-gradient(135deg, #7e22ce, #c084fc); }',
		'.dd-m3d-model { font-size: 12px; font-weight: 800; color: #f8fafc; margin-top: 5px; line-height: 1.25; word-break: break-word; }',
		'.dd-m3d-ip { font-size: 11px; font-weight: 800; font-family: monospace; color: #7dd3fc; text-decoration: none; margin-top: 2px; display: inline-block; }',
		'.dd-m3d-sig { font-size: 10px; font-weight: 700; color: #6ee7b7; margin-top: 3px; }',
		'.dd-m3d-sig.is-weak { color: #fbbf24; }',
		'.dd-m3d-tags { display: flex; flex-wrap: wrap; justify-content: center; gap: 3px; margin-top: 4px; }',
		'.dd-m3d-tag { font-size: 9.5px; font-weight: 800; padding: 1px 6px; border-radius: 999px; background: rgba(56,189,248,0.16); color: #bae6fd; border: 1px solid rgba(56,189,248,0.32); }',
		'.dd-m3d-tag.is-donor { background: rgba(168,85,247,0.22); color: #e9d5ff; border-color: rgba(192,132,252,0.45); }',
		'.dd-m3d-tag.is-auto { background: rgba(250,204,21,0.16); color: #fde68a; border-color: rgba(250,204,21,0.38); }',
		'.dd-m3d-vitals { font-size: 9.5px; font-weight: 700; color: #cbd5e1; margin-top: 4px; padding: 2px 5px; border-radius: 6px; background: rgba(30,41,59,0.75); }',
		'.dd-m3d-vitals.is-warm { color: #fde68a; background: rgba(120, 53, 15, 0.55); }',
		'.dd-m3d-vitals.is-hot { color: #fecaca; background: rgba(127, 29, 29, 0.65); }',
		'.dd-m3d-actions { display: flex; justify-content: center; gap: 4px; margin-top: 6px; flex-wrap: wrap; }',
		'.dd-m3d-btn {',
		'  border: 1px solid rgba(148, 163, 184, 0.35); background: rgba(30, 41, 59, 0.9); color: #e2e8f0;',
		'  font-size: 10px; font-weight: 700; padding: 2px 7px; border-radius: 6px; cursor: pointer;',
		'}',
		'.dd-m3d-btn:hover { background: rgba(56, 189, 248, 0.22); border-color: rgba(56, 189, 248, 0.6); }',
		'.dd-m3d-btn.is-danger { color: #fca5a5; border-color: rgba(248, 113, 113, 0.42); }',
		'.dd-m3d-btn.is-danger:hover { background: rgba(239, 68, 68, 0.25); }',
		'.dd-m3d-cur-dot {',
		'  position: absolute; top: 6px; right: 7px; width: 8px; height: 8px; border-radius: 50%;',
		'  background: #22c55e; box-shadow: 0 0 8px rgba(34, 197, 94, 0.85);',
		'}',
		'@media (prefers-reduced-motion: reduce) {',
		'  .dd-m3d-pulse { animation: none; opacity: 0.45; }',
		'  .dd-m3d-node:hover { transform: none; }',
		'}'
	].join('\n');
	document.head.appendChild(st);
}

function ipSortKey(ip) {
	var parts = String(ip || '0.0.0.0').split('.');
	var num = 0;
	for (var i = 0; i < 4; i++) num = num * 256 + (parseInt(parts[i], 10) || 0);
	return num;
}

function parseSignalMetrics(signalStr, tq) {
	var s = String(signalStr || '');
	var isWired = /Dây|wired/i.test(s);
	var rssiMatch = s.match(/-\d{2,3}/);
	var rssi = rssiMatch ? parseInt(rssiMatch[0], 10) : 0;
	var mbpsMatch = s.match(/(\d+)\s*Mbps/i);
	var mbps = mbpsMatch ? parseInt(mbpsMatch[1], 10) : (isWired ? 1000 : 0);
	var tqVal = Number(tq || 0);
	var isWeak = !isWired && ((rssi < 0 && rssi <= -72) || (tqVal > 0 && tqVal < 140));
	return { isWired: isWired, rssi: rssi, mbps: mbps, tq: tqVal, isWeak: isWeak };
}

function getThermalClass(vitals) {
	if (!vitals) return '';
	var temp = Number(vitals.temp_c || 0);
	var st = String(vitals.thermal_state || '');
	if (st === 'hot' || temp >= 75) return 'is-hot';
	if (st === 'warm' || temp >= 65) return 'is-warm';
	return '';
}

function normalizeTopology(st, fleetVitals) {
	var vitalsMap = (fleetVitals && typeof fleetVitals === 'object') ? fleetVitals : {};
	if (!st || st.success === false) return { nodes: [], edges: [], floors: [] };

	var role = st.role || 'searching_node';
	var peers = Array.isArray(st.peers) ? st.peers : [];
	var currentIp = String(st.local_ip || '192.168.1.1');
	var masterIp = String(st.master_ip || '192.168.1.1');
	var isSearching = !!st.searching;
	var isR1Tunnel = !!st.r1_lan_tunnel_active;
	var isEnabled = (!!st.enabled && !st.auto_idle && role !== 'standalone') || isR1Tunnel;

	// Special case: standalone searching_node with 0 peers
	if (role === 'searching_node' && peers.length === 0) {
		var selfNode = {
			ip: currentIp,
			parentIp: '',
			depth: 0,
			isPrimary: false,
			isCurrent: true,
			isSearching: true,
			isActive: true,
			roleText: 'ĐANG DÒ MESH',
			model: st.board_model || 'Router DOANDUY',
			name: st.local_name || '',
			mac: st.local_mac || '',
			boardName: st.board_name || '',
			isRemoteMaster: false,
			signal: '',
			tq: 0,
			donorSlotId: 0,
			relayAp: false,
			vitals: vitalsMap[currentIp] || null
		};
		return { nodes: [selfNode], edges: [], floors: [[selfNode]] };
	}

	var rootIp = (role === 'node') ? masterIp : currentIp;
	var byIp = Object.create(null);

	byIp[rootIp] = {
		ip: rootIp,
		parentIp: '',
		depth: 0,
		isPrimary: true,
		isCurrent: rootIp === currentIp,
		isSearching: isSearching && peers.length === 0,
		isActive: isEnabled || !!st.has_internet,
		roleText: 'ROUTER CHÍNH',
		model: (role === 'node' ? st.master_model : st.board_model) || 'Router Chính',
		name: (role === 'node' ? st.master_name : st.local_name) || '',
		mac: (role === 'node') ? '' : (st.local_mac || ''),
		boardName: (role === 'node') ? '' : (st.board_name || ''),
		isRemoteMaster: (role === 'node' && rootIp !== currentIp),
		signal: '',
		tq: 0,
		donorSlotId: 0,
		relayAp: false,
		vitals: vitalsMap[rootIp] || null
	};

	// Deduplicate peers deterministically by IP
	var sortedPeers = peers.slice().sort(function(a, b) {
		return ipSortKey(a && a.ip) - ipSortKey(b && b.ip);
	});
	sortedPeers.forEach(function(p) {
		if (!p || !p.ip) return;
		var pip = String(p.ip);
		if (pip === rootIp || byIp[pip]) return;
		byIp[pip] = {
			ip: pip,
			rawParent: p.parent_ip ? String(p.parent_ip) : rootIp,
			hintDepth: Number(p.tier_depth || 1),
			isPrimary: false,
			isCurrent: pip === currentIp,
			isSearching: false,
			isActive: true,
			roleText: 'ROUTER PHỤ',
			model: p.model || 'Router Phụ',
			name: p.name || '',
			mac: p.mac || '',
			boardName: p.board_name || '',
			isRemoteMaster: false,
			signal: p.signal || '',
			tq: Number(p.tq || 0),
			donorSlotId: Number(p.donor_slot_id || 0),
			relayAp: !!p.relay_ap,
			vitals: vitalsMap[pip] || null
		};
	});

	if (role === 'node' && sortedPeers.length === 0 && currentIp !== rootIp && !byIp[currentIp]) {
		byIp[currentIp] = {
			ip: currentIp,
			rawParent: rootIp,
			hintDepth: 1,
			isPrimary: false,
			isCurrent: true,
			isSearching: false,
			isActive: false,
			roleText: 'ROUTER PHỤ',
			model: st.board_model || 'Router Phụ',
			name: st.local_name || '',
			mac: st.local_mac || '',
			boardName: st.board_name || '',
			isRemoteMaster: false,
			signal: isR1Tunnel ? 'L2 Tunnel (chưa thông)' : 'Chờ kết nối',
			tq: 0,
			donorSlotId: Number(st.donor_slot_id || 0),
			relayAp: false,
			vitals: vitalsMap[currentIp] || null
		};
	}

	// Validate parents (break missing, self-parent, and multi-node cycles)
	var allIps = Object.keys(byIp);
	for (var i = 0; i < allIps.length; i++) {
		var ip = allIps[i];
		if (ip === rootIp) continue;
		var node = byIp[ip];
		var par = node.rawParent;
		if (!par || par === ip || !byIp[par]) par = rootIp;
		// Walk ancestors to detect cycles
		var seen = Object.create(null);
		seen[ip] = true;
		var cur = par;
		var cycle = false;
		var steps = 0;
		while (cur && cur !== rootIp) {
			if (seen[cur] || steps > MAX_FLOOR_DEPTH + 4) { cycle = true; break; }
			seen[cur] = true;
			var nextPar = byIp[cur] ? byIp[cur].rawParent : rootIp;
			cur = (nextPar && byIp[nextPar] && nextPar !== cur) ? nextPar : rootIp;
			steps++;
		}
		node.parentIp = cycle ? rootIp : par;
	}

	// Compute floor depth via BFS from rootIp (capped at MAX_FLOOR_DEPTH)
	var children = Object.create(null);
	for (var k = 0; k < allIps.length; k++) {
		var n = byIp[allIps[k]];
		if (n.ip === rootIp) continue;
		if (!children[n.parentIp]) children[n.parentIp] = [];
		children[n.parentIp].push(n);
	}
	Object.keys(children).forEach(function(pk) {
		children[pk].sort(function(a, b) { return ipSortKey(a.ip) - ipSortKey(b.ip); });
	});

	var queue = [byIp[rootIp]];
	var visited = Object.create(null);
	visited[rootIp] = true;
	var orderedNodes = [];
	var edges = [];

	while (queue.length > 0) {
		var curNode = queue.shift();
		orderedNodes.push(curNode);
		var kids = children[curNode.ip] || [];
		if (kids.length > 0 && !curNode.isPrimary) curNode.relayAp = true;
		for (var ci = 0; ci < kids.length; ci++) {
			var kid = kids[ci];
			if (visited[kid.ip]) continue;
			visited[kid.ip] = true;
			kid.depth = Math.min(MAX_FLOOR_DEPTH, curNode.depth + 1);
			kid.roleText = kid.depth >= 2 ? ('ROUTER PHỤ TẦNG ' + kid.depth) : 'ROUTER PHỤ';
			queue.push(kid);
			edges.push({
				from: curNode.ip,
				to: kid.ip,
				signal: kid.signal,
				tq: kid.tq,
				donorSlotId: kid.donorSlotId,
				isActive: kid.isActive
			});
		}
	}

	// Attach any disconnected orphan nodes safely onto floor 1
	for (var oi = 0; oi < allIps.length; oi++) {
		var oNode = byIp[allIps[oi]];
		if (!visited[oNode.ip]) {
			oNode.parentIp = rootIp;
			oNode.depth = 1;
			orderedNodes.push(oNode);
			edges.push({ from: rootIp, to: oNode.ip, signal: oNode.signal, tq: oNode.tq, donorSlotId: oNode.donorSlotId, isActive: oNode.isActive });
		}
	}

	var floors = [];
	for (var fi = 0; fi < orderedNodes.length; fi++) {
		var fn = orderedNodes[fi];
		if (!floors[fn.depth]) floors[fn.depth] = [];
		floors[fn.depth].push(fn);
	}
	var compactFloors = floors.filter(function(arr) { return Array.isArray(arr) && arr.length > 0; });

	return { nodes: orderedNodes, edges: edges, floors: compactFloors };
}

function createController(opts) {
	ensureStyles();
	var container = opts && opts.container;
	var onNodeAction = opts && opts.onNodeAction;
	var rpc = (opts && opts.rpc) || {};

	var active = false;
	var destroyed = false;
	var initialized = false;
	var manifest = null;
	var customMeta = Object.create(null);
	var serverNeg = Object.create(null);
	var assetCache = Object.create(null); // id -> dataUrl
	var assetInflight = Object.create(null);
	var loadQueue = [];
	var activeLoads = 0;
	var discoveryState = Object.create(null); // slug -> { status: 'inflight'|'done'|'retry', retryAt, promise }
	var nodeGenSeq = 1;
	var lastTopoSig = '';
	var lastEdgeSig = '';
	var lastState = null;
	var lastVitals = null;
	var domNodes = Object.create(null); // ip -> { el, img, ph, sigEl, vitalsEl, tagsEl, roleEl, btnReset, curAssetId }
	var currentEdges = [];
	var edgeGeoms = [];
	var particles = [];
	var rafId = 0;
	var layoutRafId = 0;
	var lastFrameTs = 0;
	var resizeObserver = null;
	var reducedMotion = false;

	if (typeof window !== 'undefined' && window.matchMedia) {
		try {
			reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
		} catch (e) {}
	}

	var hudStatusEl = E('span', { style: 'font-weight: 700; color: #7dd3fc;' }, 'Chế độ 3D Thực Tế • Góc nhìn khóa');
	var canvasEl = E('canvas', { class: 'dd-m3d-canvas' });
	var floorsEl = E('div', { class: 'dd-m3d-floors' });
	var sceneEl = E('div', { class: 'dd-m3d-scene' }, [canvasEl, floorsEl]);
	var scrollerEl = E('div', { class: 'dd-m3d-scroller' }, [sceneEl]);
	var rootEl = E('div', { class: 'dd-m3d-root' }, [
		E('div', { class: 'dd-m3d-hud-bar' }, [
			E('div', { class: 'dd-m3d-legend' }, [
				E('span', {}, [E('span', { class: 'dd-m3d-dot', style: 'background:#38bdf8;' }), 'Chính / Mạnh']),
				E('span', {}, [E('span', { class: 'dd-m3d-dot', style: 'background:#10b981;' }), 'Relay']),
				E('span', {}, [E('span', { class: 'dd-m3d-dot', style: 'background:#c084fc;' }), 'Góp 5G']),
				E('span', {}, [E('span', { class: 'dd-m3d-dot', style: 'background:#f59e0b;' }), 'Nóng / Sóng yếu'])
			]),
			hudStatusEl
		]),
		scrollerEl
	]);

	if (container) container.appendChild(rootEl);

	function applyImageToNode(ip, dataUrl, isCustom, slug, expectedGen, priority) {
		var rec = domNodes[ip];
		if (!rec || !SAFE_DATAURL_RX.test(String(dataUrl || ''))) return;
		if (expectedGen && rec.gen !== expectedGen) return;
		var curPri = rec.imgPri || 0;
		var nextPri = priority || 1;
		if (nextPri < curPri) return;
		rec.imgPri = nextPri;
		if (rec.img.src !== dataUrl) rec.img.src = dataUrl;
		rec.img.style.display = 'block';
		rec.ph.style.display = 'none';
		if (rec.btnReset) {
			rec.btnReset.style.display = isCustom ? 'inline-block' : 'none';
			rec.btnReset.dataset.slug = slug || '';
		}
	}

	function pumpQueue() {
		while (activeLoads < MAX_CONCURRENT_LOADS && loadQueue.length > 0 && !destroyed) {
			var task = loadQueue.shift();
			if (assetCache[task.cacheKey]) {
				task.resolve(assetCache[task.cacheKey]);
				continue;
			}
			activeLoads++;
			task.run().then(function(url) {
				activeLoads--;
				if (url) assetCache[task.cacheKey] = url;
				delete assetInflight[task.cacheKey];
				task.resolve(url || '');
				pumpQueue();
			}, function() {
				activeLoads--;
				delete assetInflight[task.cacheKey];
				task.resolve('');
				pumpQueue();
			});
		}
	}

	function enqueueAsset(cacheKey, runner) {
		if (assetCache[cacheKey]) return Promise.resolve(assetCache[cacheKey]);
		if (assetInflight[cacheKey]) return assetInflight[cacheKey];
		var p = new Promise(function(resolve) {
			loadQueue.push({ cacheKey: cacheKey, run: runner, resolve: resolve });
			pumpQueue();
		});
		assetInflight[cacheKey] = p;
		return p;
	}

	function fetchCatalogAsset(resolved) {
		var key = 'cat:' + resolved.id;
		return enqueueAsset(key, function() {
			return fetch(resolved.assetUrl, {
				method: 'GET',
				credentials: 'same-origin',
				cache: 'force-cache'
			}).then(function(res) {
				if (!res.ok) return '';
				return res.json();
			}).then(function(doc) {
				var u = doc && doc.dataUrl;
				return SAFE_DATAURL_RX.test(String(u || '')) ? u : '';
			}).catch(function() { return ''; });
		});
	}

	function fetchCustomAsset(slug) {
		var key = 'cust:' + slug;
		return enqueueAsset(key, function() {
			if (!rpc.getIcons) return Promise.resolve('');
			return Promise.resolve(rpc.getIcons(slug)).then(function(res) {
				var u = res && res.success && res.dataUrl;
				return SAFE_DATAURL_RX.test(String(u || '')) ? u : '';
			}).catch(function() { return ''; });
		});
	}

	function applySlugResultToMatchingNodes(slug, res, model) {
		var ips = Object.keys(domNodes);
		for (var i = 0; i < ips.length; i++) {
			var r = domNodes[ips[i]];
			if (!r || r.discoverySlug !== slug) continue;
			if (r.autoBadge) r.autoBadge.style.display = 'none';
			if (res && res.cutoutOk && res.dataUrl && SAFE_DATAURL_RX.test(res.dataUrl)) {
				applyImageToNode(ips[i], res.dataUrl, res.savedOk, slug, r.gen, 2);
			}
		}
		if (res && res.savedOk && res.dataUrl && SAFE_DATAURL_RX.test(res.dataUrl)) {
			customMeta[slug] = { slug: slug, model: model };
			assetCache['cust:' + slug] = res.dataUrl;
		}
	}

	function maybeAutoDiscover(node, resolved, rec) {
		if (!resolved.needsAutoFetch || !resolved.discoveryModel) return;
		var slug = matcher.slugifyModel(resolved.discoveryModel);
		if (!slug) return;
		if (cutout.isNegativeCached(slug, serverNeg)) return;
		rec.discoverySlug = slug;
		var ds = discoveryState[slug];
		var now = Date.now();
		if (ds) {
			if (ds.status === 'done') return;
			if (ds.status === 'retry' && now < ds.retryAt) return;
			if (ds.status === 'inflight') {
				if (rec.autoBadge) rec.autoBadge.style.display = 'inline-block';
				return;
			}
		}

		if (rec.autoBadge) rec.autoBadge.style.display = 'inline-block';
		var p = cutout.autoDiscoverAndSave({
			slug: slug,
			model: resolved.discoveryModel,
			serverNeg: serverNeg,
			isCancelled: function() { return destroyed; },
			rpc: {
				discoverIcon: rpc.discoverIcon,
				saveIcon: rpc.saveIcon
			}
		}).then(function(res) {
			if (destroyed) return;
			if (res && res.cutoutOk && res.savedOk) {
				discoveryState[slug] = { status: 'done', retryAt: 0 };
			} else if (res && res.retryable) {
				discoveryState[slug] = { status: 'retry', retryAt: Date.now() + 60000 };
			} else {
				discoveryState[slug] = { status: 'done', retryAt: 0 };
			}
			applySlugResultToMatchingNodes(slug, res, resolved.discoveryModel);
		}).catch(function() {
			if (destroyed) return;
			discoveryState[slug] = { status: 'retry', retryAt: Date.now() + 60000 };
			applySlugResultToMatchingNodes(slug, null, resolved.discoveryModel);
		});
		discoveryState[slug] = { status: 'inflight', retryAt: 0, promise: p };
	}

	function initCatalogOnce() {
		if (initialized) return Promise.resolve();
		initialized = true;
		hudStatusEl.textContent = 'Đang tải thư viện 90 mẫu Router...';
		var pManifest = fetch(MANIFEST_URL, { credentials: 'same-origin', cache: 'force-cache' })
			.then(function(r) { return r.ok ? r.json() : null; })
			.catch(function() { return null; });
		var pCustom = rpc.getIcons
			? Promise.resolve(rpc.getIcons('')).catch(function() { return null; })
			: Promise.resolve(null);
		return Promise.all([pManifest, pCustom]).then(function(results) {
			if (destroyed) return;
			manifest = results[0] || { devices: [] };
			var custRes = results[1];
			if (custRes && custRes.success) {
				customMeta = (custRes.items && typeof custRes.items === 'object') ? custRes.items : Object.create(null);
				serverNeg = (custRes.neg && typeof custRes.neg === 'object') ? custRes.neg : Object.create(null);
			}
			var count = Array.isArray(manifest.devices) ? manifest.devices.length : 0;
			hudStatusEl.textContent = count > 0
				? ('Kho ' + count + ' mẫu thật • Tự nhận diện & AUTO')
				: 'Chế độ 3D Thực Tế (dùng biểu tượng dự phòng)';
			if (lastState && active) update(lastState, lastVitals, true);
		});
	}

	function recomputeEdgesAndSize() {
		if (!sceneEl.isConnected) return;
		var sRect = sceneEl.getBoundingClientRect();
		if (sRect.width < 10 || sRect.height < 10) return;

		var dpr = Math.min((typeof window !== 'undefined' && window.devicePixelRatio) || 1, 2);
		var targetW = Math.round(sRect.width * dpr);
		var targetH = Math.round(sRect.height * dpr);
		if (canvasEl.width !== targetW || canvasEl.height !== targetH) {
			canvasEl.width = targetW;
			canvasEl.height = targetH;
		}

		edgeGeoms = [];
		for (var i = 0; i < currentEdges.length; i++) {
			var e = currentEdges[i];
			var srcRec = domNodes[e.from];
			var dstRec = domNodes[e.to];
			if (!srcRec || !dstRec || !srcRec.pedestal || !dstRec.pedestal) continue;
			var r1 = srcRec.pedestal.getBoundingClientRect();
			var r2 = dstRec.pedestal.getBoundingClientRect();
			var x1 = (r1.left + r1.width * 0.5) - sRect.left;
			var y1 = (r1.bottom - 18) - sRect.top;
			var x2 = (r2.left + r2.width * 0.5) - sRect.left;
			var y2 = (r2.top + r2.height * 0.5 + 14) - sRect.top;
			var dy = Math.max(46, Math.abs(y2 - y1) * 0.55);
			var metrics = parseSignalMetrics(e.signal, e.tq);
			edgeGeoms.push({
				x1: x1, y1: y1, cx1: x1, cy1: y1 + dy,
				cx2: x2, cy2: y2 - dy, x2: x2, y2: y2,
				isDonor: e.donorSlotId > 0,
				isWeak: metrics.isWeak,
				isWired: metrics.isWired,
				isActive: e.isActive !== false,
				speed: metrics.isWired ? 0.55 : Math.max(0.18, Math.min(0.62, (metrics.mbps || 800) / 5000 + 0.16))
			});
		}

		particles = [];
		for (var gi = 0; gi < edgeGeoms.length; gi++) {
			var g = edgeGeoms[gi];
			if (!g.isActive) continue;
			particles.push({ edge: gi, t: Math.random(), dir: 1, color: g.isWeak ? '#fbbf24' : (g.isWired ? '#60a5fa' : '#38bdf8') });
			if (g.isDonor) {
				particles.push({ edge: gi, t: Math.random(), dir: -1, color: '#c084fc' });
			}
		}
		drawFrame(0);
	}

	function bezierPoint(g, t) {
		var u = 1 - t;
		var tt = t * t, uu = u * u;
		var uuu = uu * u, ttt = tt * t;
		return {
			x: uuu * g.x1 + 3 * uu * t * g.cx1 + 3 * u * tt * g.cx2 + ttt * g.x2,
			y: uuu * g.y1 + 3 * uu * t * g.cy1 + 3 * u * tt * g.cy2 + ttt * g.y2
		};
	}

	function drawFrame(dt) {
		if (!canvasEl.getContext) return;
		var ctx = canvasEl.getContext('2d');
		if (!ctx) return;
		var dpr = Math.min((typeof window !== 'undefined' && window.devicePixelRatio) || 1, 2);
		ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
		ctx.clearRect(0, 0, canvasEl.width / dpr, canvasEl.height / dpr);

		for (var i = 0; i < edgeGeoms.length; i++) {
			var g = edgeGeoms[i];
			ctx.save();
			ctx.beginPath();
			ctx.moveTo(g.x1, g.y1);
			ctx.bezierCurveTo(g.cx1, g.cy1, g.cx2, g.cy2, g.x2, g.y2);
			if (!g.isActive) {
				ctx.setLineDash([5, 6]);
				ctx.strokeStyle = 'rgba(148, 163, 184, 0.42)';
				ctx.lineWidth = 2;
			} else if (g.isWeak) {
				ctx.setLineDash([6, 5]);
				ctx.strokeStyle = 'rgba(245, 158, 11, 0.72)';
				ctx.lineWidth = 2.4;
			} else if (g.isDonor) {
				ctx.strokeStyle = 'rgba(192, 132, 252, 0.68)';
				ctx.lineWidth = 2.8;
				ctx.shadowColor = 'rgba(168, 85, 247, 0.6)';
				ctx.shadowBlur = 8;
			} else {
				ctx.strokeStyle = g.isWired ? 'rgba(96, 165, 250, 0.72)' : 'rgba(56, 189, 248, 0.62)';
				ctx.lineWidth = 2.5;
				ctx.shadowColor = 'rgba(56, 189, 248, 0.5)';
				ctx.shadowBlur = 7;
			}
			ctx.stroke();
			ctx.restore();
		}

		if (reducedMotion || dt < 0) return;
		for (var pi = 0; pi < particles.length; pi++) {
			var pt = particles[pi];
			var ge = edgeGeoms[pt.edge];
			if (!ge) continue;
			pt.t += dt * ge.speed * pt.dir;
			if (pt.t > 1) pt.t -= 1;
			if (pt.t < 0) pt.t += 1;
			var p0 = bezierPoint(ge, pt.t);
			var p1 = bezierPoint(ge, Math.max(0, Math.min(1, pt.t - 0.06 * pt.dir)));
			ctx.save();
			var grad = ctx.createLinearGradient(p1.x, p1.y, p0.x, p0.y);
			grad.addColorStop(0, 'rgba(56, 189, 248, 0)');
			grad.addColorStop(1, pt.color);
			ctx.strokeStyle = grad;
			ctx.lineWidth = 3.2;
			ctx.lineCap = 'round';
			ctx.beginPath();
			ctx.moveTo(p1.x, p1.y);
			ctx.lineTo(p0.x, p0.y);
			ctx.stroke();
			ctx.fillStyle = '#f8fafc';
			ctx.shadowColor = pt.color;
			ctx.shadowBlur = 10;
			ctx.beginPath();
			ctx.arc(p0.x, p0.y, 2.8, 0, Math.PI * 2);
			ctx.fill();
			ctx.restore();
		}
	}

	function stopLoop() {
		if (layoutRafId) {
			if (typeof cancelAnimationFrame === 'function') cancelAnimationFrame(layoutRafId);
			layoutRafId = 0;
		}
		if (rafId) {
			if (typeof cancelAnimationFrame === 'function') cancelAnimationFrame(rafId);
			rafId = 0;
		}
		lastFrameTs = 0;
	}

	function canAnimate() {
		if (destroyed || !active || reducedMotion) return false;
		if (typeof document !== 'undefined' && document.hidden) return false;
		if (!rootEl.isConnected) return false;
		if (typeof rootEl.offsetParent !== 'undefined' && rootEl.offsetParent === null) return false;
		return true;
	}

	function tick(ts) {
		rafId = 0;
		if (!canAnimate()) return;
		var dt = lastFrameTs ? Math.min(0.05, Math.max(0, (ts - lastFrameTs) / 1000)) : 0.016;
		lastFrameTs = ts;
		drawFrame(dt);
		if (typeof requestAnimationFrame === 'function') {
			rafId = requestAnimationFrame(tick);
		}
	}

	function ensureLoop() {
		if (!canAnimate() || rafId || typeof requestAnimationFrame !== 'function') return;
		rafId = requestAnimationFrame(tick);
	}

	function formatVitalsText(v) {
		if (!v) return '';
		var parts = [];
		if (typeof v.cpu_pct === 'number') parts.push('CPU ' + v.cpu_pct + '%');
		if (v.temp_c) parts.push(v.temp_c + '°C');
		if (v.mem_avail_mb) parts.push(v.mem_avail_mb + 'MB');
		parts.push(v.offload || 'CPU');
		return parts.join(' · ');
	}

	function buildNodeElement(node, resolved) {
		var thermalCls = getThermalClass(node.vitals);
		var cls = ['dd-m3d-node'];
		if (node.isPrimary) cls.push('is-main');
		if (node.relayAp && !node.isPrimary) cls.push('is-relay');
		if (node.donorSlotId > 0) cls.push('is-donor');
		if (!node.isActive) cls.push('is-offline');
		if (thermalCls) cls.push(thermalCls);

		var img = E('img', {
			class: 'dd-m3d-img',
			alt: node.model || 'Router',
			style: 'display: none;'
		});
		var ph = E('div', { class: 'dd-m3d-img-ph' }, [resolved.short || 'Router']);
		var pedestalChildren = [E('div', { class: 'dd-m3d-ring' }), ph, img];
		if (node.isSearching) pedestalChildren.push(E('div', { class: 'dd-m3d-pulse' }));
		var pedestal = E('div', { class: 'dd-m3d-pedestal' }, pedestalChildren);

		var safeUrl = (!node.isCurrent && node.ip && SAFE_HTTP_URL_RX.test('http://' + node.ip)) ? ('http://' + node.ip) : '';
		var ipEl = safeUrl
			? E('a', { class: 'dd-m3d-ip', href: safeUrl, target: '_blank', rel: 'noopener noreferrer' }, [node.ip + ' ↗'])
			: E('div', { class: 'dd-m3d-ip' }, [node.ip || '']);

		var sigMetrics = parseSignalMetrics(node.signal, node.tq);
		var sigText = node.signal
			? ((sigMetrics.isWired ? '🔌 ' : '📶 ') + node.signal + (node.tq > 0 ? (' · TQ ' + node.tq + '/255') : ''))
			: '';
		var sigEl = E('div', {
			class: 'dd-m3d-sig' + (sigMetrics.isWeak ? ' is-weak' : ''),
			style: sigText ? '' : 'display: none;'
		}, [sigText]);

		var autoBadge = E('span', { class: 'dd-m3d-tag is-auto', style: 'display: none;' }, ['AUTO...']);
		var tagsEl = E('div', { class: 'dd-m3d-tags' }, [
			node.depth >= 2 ? E('span', { class: 'dd-m3d-tag' }, ['Tầng ' + node.depth]) : E('span', { style: 'display:none;' }),
			node.relayAp && !node.isPrimary ? E('span', { class: 'dd-m3d-tag' }, ['Relay T' + (node.depth || 1)]) : E('span', { style: 'display:none;' }),
			node.donorSlotId > 0 ? E('span', { class: 'dd-m3d-tag is-donor' }, ['Góp 5G #' + node.donorSlotId]) : E('span', { style: 'display:none;' }),
			autoBadge
		]);

		var vText = formatVitalsText(node.vitals);
		var vitalsEl = E('div', {
			class: 'dd-m3d-vitals' + (thermalCls ? (' ' + thermalCls) : ''),
			style: vText ? '' : 'display: none;'
		}, [vText]);

		var btnReset = E('button', {
			type: 'button',
			class: 'dd-m3d-btn',
			title: 'Xóa ảnh AUTO đã lưu để tìm lại',
			style: resolved.isCustom ? '' : 'display: none;',
			click: function() {
				var slug = btnReset.dataset.slug || '';
				if (!slug || !rpc.deleteIcon) return;
				Promise.resolve(rpc.deleteIcon(slug)).then(function(r) {
					if (r && r.success) {
						delete customMeta[slug];
						delete assetCache['cust:' + slug];
						delete discoveryState[slug];
						if (lastState) update(lastState, lastVitals, true);
					}
				}).catch(function() {});
			}
		}, ['↺ Ảnh']);

		var actionBtns = [];
		if (onNodeAction) {
			actionBtns.push(E('button', {
				type: 'button', class: 'dd-m3d-btn',
				title: 'Nháy đèn LED 15 giây để nhận diện vị trí router',
				click: function() { onNodeAction(node.ip, 'locate_led'); }
			}, ['💡 Đèn']));
			if (!node.isPrimary && node.ip) {
				actionBtns.push(E('button', {
					type: 'button', class: 'dd-m3d-btn is-danger',
					title: 'Khởi động lại riêng Node phụ này',
					click: function() {
						if (confirm('Khởi động lại Node phụ ' + node.ip + '?')) {
							onNodeAction(node.ip, 'reboot');
						}
					}
				}, ['🔄 Reboot']));
			}
		}
		if (rpc.deleteIcon) actionBtns.push(btnReset);

		var card = E('div', { class: 'dd-m3d-card' }, [
			node.isCurrent ? E('span', { class: 'dd-m3d-cur-dot', title: 'Thiết bị đang mở trình duyệt' }) : E('span', { style: 'display:none;' }),
			E('div', { class: 'dd-m3d-role' }, [node.roleText]),
			E('div', { class: 'dd-m3d-model' }, [node.model]),
			ipEl,
			sigEl,
			tagsEl,
			vitalsEl,
			actionBtns.length > 0 ? E('div', { class: 'dd-m3d-actions' }, actionBtns) : E('span', { style: 'display:none;' })
		]);

		var el = E('div', { class: cls.join(' ') }, [pedestal, card]);
		var baseCls = ['dd-m3d-node'];
		if (node.isPrimary) baseCls.push('is-main');
		if (node.relayAp && !node.isPrimary) baseCls.push('is-relay');
		if (node.donorSlotId > 0) baseCls.push('is-donor');
		if (!node.isActive) baseCls.push('is-offline');
		return {
			el: el,
			gen: nodeGenSeq++,
			imgPri: 0,
			discoverySlug: '',
			baseCls: baseCls,
			pedestal: pedestal,
			img: img,
			ph: ph,
			sigEl: sigEl,
			vitalsEl: vitalsEl,
			autoBadge: autoBadge,
			btnReset: btnReset,
			curAssetId: resolved.id
		};
	}

	function resolveRouterMeta(node) {
		return matcher.resolveRouter({
			board_name: node.boardName,
			model: node.model,
			name: node.name,
			mac: node.mac,
			isRemoteMaster: node.isRemoteMaster,
			has5G: /5g|cpe|zx7981|rm520/i.test(node.model || '')
		}, manifest || { devices: [] }, customMeta);
	}

	function startImageLoad(node, resolved, rec) {
		var capturedGen = rec.gen;
		if (resolved.isCustom) {
			fetchCustomAsset(resolved.id).then(function(u) {
				if (u && !destroyed) applyImageToNode(node.ip, u, true, resolved.id, capturedGen, 3);
			});
		} else if (manifest && manifest.devices && manifest.devices.length > 0) {
			fetchCatalogAsset(resolved).then(function(u) {
				if (u && !destroyed) applyImageToNode(node.ip, u, false, '', capturedGen, 1);
			});
			if (resolved.needsAutoFetch) maybeAutoDiscover(node, resolved, rec);
		}
	}

	function update(st, fleetVitals, forceRebuild) {
		lastState = st;
		lastVitals = fleetVitals;
		if (!active || destroyed) return;

		var topo = normalizeTopology(st, fleetVitals);
		currentEdges = topo.edges;

		var sig = topo.nodes.map(function(n) {
			return [n.ip, n.parentIp, n.depth, n.model, n.isActive ? 1 : 0, n.isSearching ? 1 : 0, n.donorSlotId, n.relayAp ? 1 : 0].join(':');
		}).join('|') + '|' + (manifest && manifest.devices ? manifest.devices.length : 0);

		var edgeSig = topo.edges.map(function(e) {
			return [e.from, e.to, e.signal, e.tq, e.donorSlotId, e.isActive ? 1 : 0].join(':');
		}).join('|');

		if (!forceRebuild && sig === lastTopoSig) {
			// In-place update of vitals, signal, thermal ring, and edge canvas styles
			for (var ui = 0; ui < topo.nodes.length; ui++) {
				var un = topo.nodes[ui];
				var ur = domNodes[un.ip];
				if (!ur) continue;
				var m = parseSignalMetrics(un.signal, un.tq);
				var sTxt = un.signal ? ((m.isWired ? '🔌 ' : '📶 ') + un.signal + (un.tq > 0 ? (' · TQ ' + un.tq + '/255') : '')) : '';
				ur.sigEl.textContent = sTxt;
				ur.sigEl.style.display = sTxt ? '' : 'none';
				ur.sigEl.className = 'dd-m3d-sig' + (m.isWeak ? ' is-weak' : '');
				var vTxt = formatVitalsText(un.vitals);
				var tCls = getThermalClass(un.vitals);
				ur.vitalsEl.textContent = vTxt;
				ur.vitalsEl.style.display = vTxt ? '' : 'none';
				ur.vitalsEl.className = 'dd-m3d-vitals' + (tCls ? (' ' + tCls) : '');
				if (ur.baseCls) {
					ur.el.className = ur.baseCls.join(' ') + (tCls ? (' ' + tCls) : '');
				}
				// Retry eligible AUTO discovery after backoff even when topology is unchanged or cutout was unsaved
				if (manifest && manifest.devices && manifest.devices.length > 0) {
					var rm = resolveRouterMeta(un);
					if (rm && rm.needsAutoFetch) maybeAutoDiscover(un, rm, ur);
				}
			}
			if (edgeSig !== lastEdgeSig) {
				lastEdgeSig = edgeSig;
				recomputeEdgesAndSize();
			}
			ensureLoop();
			return;
		}

		lastTopoSig = sig;
		lastEdgeSig = edgeSig;
		while (floorsEl.firstChild) floorsEl.removeChild(floorsEl.firstChild);
		domNodes = Object.create(null);

		var pendingLoads = [];
		var maxRow = 1;
		for (var fi = 0; fi < topo.floors.length; fi++) {
			var fNodes = topo.floors[fi];
			if (fNodes.length > maxRow) maxRow = fNodes.length;
			var floorLabel = fi === 0 ? 'Tầng Trệt · Trung Tâm' : (fi === 1 ? 'Tầng 1 · Trạm Tiếp Sóng' : ('Tầng ' + fi + ' · Mở Rộng Đa Tầng'));
			var rowEl = E('div', { class: 'dd-m3d-row' });
			for (var ni = 0; ni < fNodes.length; ni++) {
				var nd = fNodes[ni];
				var resolved = resolveRouterMeta(nd);
				var built = buildNodeElement(nd, resolved);
				domNodes[nd.ip] = built;
				rowEl.appendChild(built.el);
				pendingLoads.push({ node: nd, resolved: resolved, rec: built });
			}
			var fEl = E('div', { class: 'dd-m3d-floor depth-' + Math.min(2, fi) }, [
				E('div', { class: 'dd-m3d-slab' }),
				E('div', { class: 'dd-m3d-floor-label' }, [floorLabel]),
				rowEl
			]);
			floorsEl.appendChild(fEl);
		}
		for (var pl = 0; pl < pendingLoads.length; pl++) {
			startImageLoad(pendingLoads[pl].node, pendingLoads[pl].resolved, pendingLoads[pl].rec);
		}

		sceneEl.style.minWidth = Math.max(680, maxRow * 218 + 40) + 'px';
		if (typeof requestAnimationFrame === 'function') {
			if (layoutRafId && typeof cancelAnimationFrame === 'function') cancelAnimationFrame(layoutRafId);
			layoutRafId = requestAnimationFrame(function() {
				layoutRafId = 0;
				if (!active || destroyed) return;
				recomputeEdgesAndSize();
				ensureLoop();
			});
		} else {
			recomputeEdgesAndSize();
		}
	}

	function onVisChange() {
		if (canAnimate()) {
			recomputeEdgesAndSize();
			ensureLoop();
		} else {
			stopLoop();
		}
	}

	function onWindowResize() {
		if (active && !destroyed) recomputeEdgesAndSize();
	}

	if (typeof document !== 'undefined' && document.addEventListener) {
		document.addEventListener('visibilitychange', onVisChange);
	}
	if (typeof window !== 'undefined' && window.addEventListener) {
		window.addEventListener('resize', onWindowResize);
	}
	if (typeof ResizeObserver !== 'undefined') {
		try {
			resizeObserver = new ResizeObserver(function() {
				if (active && !destroyed) recomputeEdgesAndSize();
			});
			resizeObserver.observe(sceneEl);
		} catch (e) {}
	}

	function setActive(isOn) {
		active = !!isOn;
		if (active) {
			initCatalogOnce().then(function() {
				if (active && lastState) {
					update(lastState, lastVitals, false);
					ensureLoop();
				}
			});
			ensureLoop();
		} else {
			stopLoop();
		}
	}

	function destroy() {
		destroyed = true;
		active = false;
		stopLoop();
		loadQueue.length = 0;
		if (typeof document !== 'undefined' && document.removeEventListener) {
			document.removeEventListener('visibilitychange', onVisChange);
		}
		if (typeof window !== 'undefined' && window.removeEventListener) {
			window.removeEventListener('resize', onWindowResize);
		}
		if (resizeObserver) {
			try { resizeObserver.disconnect(); } catch (e) {}
			resizeObserver = null;
		}
	}

	return {
		element: rootEl,
		setActive: setActive,
		update: update,
		destroy: destroy,
		isAnimating: function() { return rafId !== 0; }
	};
}

return baseclass.extend({
	normalizeTopology: normalizeTopology,
	parseSignalMetrics: parseSignalMetrics,
	createController: createController
});
// [/VERIFIED-GOLDEN]
