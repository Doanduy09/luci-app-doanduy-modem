// [VERIFIED-GOLDEN: mesh-3d-hardware-view-r254 | 2026-12-30 | DO NOT MODIFY UNLESS TARGETED]
'use strict';
'require baseclass';
'require doanduy.mesh_router_matcher as matcher';
'require doanduy.mesh_cutout as cutout';

var MANIFEST_URL = '/luci-static/resources/doanduy/routers/manifest.json?v=r261';
var SAFE_DATAURL_RX = /^data:image\/(webp|png);base64,[A-Za-z0-9+/=]+$/;
var SAFE_HTTP_URL_RX = /^https?:\/\/[0-9A-Za-z.:\[\]-]+$/;
var MAX_FLOOR_DEPTH = 6;
var MAX_CONCURRENT_LOADS = 3;
var GALLERY_PAGE_SIZE = 16;
var ZOOM_STEPS = [0.35, 0.45, 0.55, 0.65, 0.75, 0.85, 1.0, 1.15, 1.25];
var DETAILS_CACHE_MS = 10000;
var NEG_STATE_TTL_MS = 7200 * 1000;
var DEFAULT_TELEMETRY_GRACE_MS = 2500;

function ensureStyles() {
	if (typeof document === 'undefined' || !document.head) return;
	if (document.getElementById('dd-mesh-3d-css')) return;
	var st = document.createElement('style');
	st.id = 'dd-mesh-3d-css';
	st.textContent = [
		'.dd-m3d-root {',
		'  position: relative; width: 100%; border-radius: 16px; overflow: hidden;',
		'  background: radial-gradient(ellipse at 50% 8%, #1e293b 0%, #0f172a 55%, #020617 100%);',
		'  border: 1px solid rgba(56, 189, 248, 0.28); padding: 14px 16px 24px; box-sizing: border-box;',
		'  box-shadow: inset 0 1px 0 rgba(255,255,255,0.08), 0 18px 42px rgba(2, 6, 23, 0.38);',
		'  color: #e2e8f0; font-family: system-ui, -apple-system, sans-serif;',
		'}',
		'.dd-m3d-root.is-fs-fallback {',
		'  position: fixed; inset: 0; z-index: 9999; border-radius: 0; overflow-y: auto;',
		'  width: 100vw; height: 100vh; padding: 18px 20px 28px;',
		'}',
		'.dd-m3d-root:fullscreen { width: 100%; height: 100%; border-radius: 0; overflow-y: auto; }',
		'.dd-m3d-hud-bar {',
		'  display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px;',
		'  margin-bottom: 10px; position: relative; z-index: 6; font-size: 11px; color: #94a3b8;',
		'  padding-bottom: 9px; border-bottom: 1px solid rgba(148, 163, 184, 0.16);',
		'}',
		'.dd-m3d-chips { display: flex; flex-wrap: wrap; gap: 6px; align-items: center; }',
		'.dd-m3d-chip {',
		'  display: inline-flex; align-items: center; gap: 4px; padding: 3px 9px; border-radius: 999px;',
		'  font-size: 10.5px; font-weight: 800; color: #e2e8f0;',
		'  background: rgba(15, 23, 42, 0.78); border: 1px solid rgba(148, 163, 184, 0.28);',
		'}',
		'.dd-m3d-chip.is-ok { color: #86efac; border-color: rgba(34, 197, 94, 0.35); background: rgba(20, 83, 45, 0.35); }',
		'.dd-m3d-chip.is-warn { color: #fde68a; border-color: rgba(245, 158, 11, 0.45); background: rgba(120, 53, 15, 0.42); }',
		'.dd-m3d-chip.is-radio { color: #7dd3fc; border-color: rgba(56, 189, 248, 0.38); background: rgba(12, 74, 110, 0.42); }',
		'.dd-m3d-ctrl-bar { display: flex; flex-wrap: wrap; gap: 5px; align-items: center; }',
		'.dd-m3d-ctrl-btn {',
		'  border: 1px solid rgba(148, 163, 184, 0.35); background: rgba(15, 23, 42, 0.85); color: #e2e8f0;',
		'  font-size: 11px; font-weight: 800; padding: 3px 8px; border-radius: 8px; cursor: pointer;',
		'}',
		'.dd-m3d-ctrl-btn:hover { border-color: rgba(56, 189, 248, 0.7); background: rgba(30, 58, 138, 0.45); }',
		'.dd-m3d-ctrl-btn.is-active { border-color: #38bdf8; background: rgba(14, 116, 144, 0.55); color: #e0f2fe; }',
		'@media (max-width: 640px) {',
		'  .dd-m3d-root { padding: 10px 8px 16px; border-radius: 12px; }',
		'  .dd-m3d-hud-bar { gap: 6px; font-size: 10px; }',
		'  .dd-m3d-legend { gap: 6px; font-size: 9.5px; }',
		'  .dd-m3d-ctrl-btn { padding: 3px 6px; font-size: 10px; }',
		'}',
		'.dd-m3d-legend { display: flex; flex-wrap: wrap; gap: 9px; align-items: center; font-size: 10.5px; color: #94a3b8; margin-bottom: 6px; }',
		'.dd-m3d-dot { display: inline-block; width: 8px; height: 8px; border-radius: 50%; margin-right: 4px; vertical-align: middle; }',
		'.dd-m3d-scroller { position: relative; width: 100%; overflow-x: auto; overflow-y: hidden; padding: 8px 0 10px; }',
		'.dd-m3d-zoomwrap { position: relative; margin: 0 auto; }',
		'.dd-m3d-scene { position: relative; min-width: 680px; width: 680px; padding: 8px 12px 14px; box-sizing: border-box; transform-origin: top left; }',
		'.dd-m3d-canvas { position: absolute; left: 0; top: 0; width: 100%; height: 100%; pointer-events: none; z-index: 2; }',
		'.dd-m3d-floors { position: relative; z-index: 3; display: flex; flex-direction: column; gap: 50px; }',
		'.dd-m3d-floor { position: relative; padding: 20px 20px 22px; }',
		'.dd-m3d-slab {',
		'  position: absolute; left: 10px; right: 10px; top: 18px; bottom: 0; border-radius: 22px;',
		'  background:',
		'    repeating-linear-gradient(90deg, rgba(125, 211, 252, 0.06) 0 1px, transparent 1px 42px),',
		'    repeating-linear-gradient(0deg, rgba(125, 211, 252, 0.06) 0 1px, transparent 1px 32px),',
		'    linear-gradient(155deg, rgba(30, 58, 138, 0.28) 0%, rgba(15, 23, 42, 0.58) 55%, rgba(8, 47, 73, 0.34) 100%);',
		'  border: 1px solid rgba(125, 211, 252, 0.26);',
		'  box-shadow: 0 18px 34px rgba(2, 6, 23, 0.45), inset 0 1px 0 rgba(255, 255, 255, 0.14);',
		'  transform: perspective(1200px) rotateX(16deg); transform-origin: center center;',
		'  pointer-events: none; z-index: 0;',
		'}',
		'.dd-m3d-floor.depth-0 .dd-m3d-slab { border-color: rgba(56, 189, 248, 0.46); }',
		'.dd-m3d-floor.depth-2 .dd-m3d-slab { border-color: rgba(167, 139, 250, 0.36); }',
		'.dd-m3d-floor-label {',
		'  position: absolute; left: 26px; top: -4px; z-index: 4; font-size: 10.5px; font-weight: 800;',
		'  letter-spacing: 0.7px; text-transform: uppercase; padding: 3px 10px; border-radius: 999px;',
		'  color: #e0f2fe; background: rgba(15, 23, 42, 0.9); border: 1px solid rgba(56, 189, 248, 0.35);',
		'}',
		'.dd-m3d-row {',
		'  position: relative; z-index: 3; display: flex; justify-content: space-evenly;',
		'  align-items: flex-start; gap: 18px; flex-wrap: nowrap; padding-top: 8px;',
		'}',
		'.dd-m3d-node {',
		'  position: relative; width: 196px; flex: 0 0 196px; display: flex; flex-direction: column;',
		'  align-items: center; text-align: center; transition: transform 0.18s ease;',
		'}',
		'.dd-m3d-node:hover { transform: translateY(-4px); }',
		'.dd-m3d-node.is-selected .dd-m3d-card { border-color: #38bdf8; box-shadow: 0 0 0 2px rgba(56,189,248,0.4), 0 12px 26px rgba(2,6,23,0.6); }',
		'.dd-m3d-pedestal {',
		'  position: relative; width: 148px; height: 112px; display: flex; align-items: flex-end;',
		'  justify-content: center; margin-bottom: 6px; cursor: pointer;',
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
		'.dd-m3d-node.is-offline .dd-m3d-ring { border-color: rgba(239, 68, 68, 0.62); box-shadow: none; }',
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
		'  transition: opacity 0.22s ease;',
		'}',
		'.dd-m3d-img-ph {',
		'  position: relative; z-index: 3; width: 88px; height: 64px; margin-bottom: 22px;',
		'  border-radius: 12px; border: 1px dashed rgba(148, 163, 184, 0.45);',
		'  display: flex; align-items: center; justify-content: center; font-size: 10.5px; color: #94a3b8;',
		'  background: rgba(15, 23, 42, 0.45); padding: 4px; box-sizing: border-box;',
		'}',
		'.dd-m3d-card {',
		'  width: 100%; box-sizing: border-box; border-radius: 12px; padding: 8px 10px 9px;',
		'  background: rgba(15, 23, 42, 0.86); border: 1px solid rgba(148, 163, 184, 0.28);',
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
		'.dd-m3d-tag.is-pin { background: rgba(34,197,94,0.16); color: #86efac; border-color: rgba(34,197,94,0.35); }',
		'.dd-m3d-vitals { font-size: 9.5px; font-weight: 700; color: #cbd5e1; margin-top: 4px; padding: 2px 5px; border-radius: 6px; background: rgba(30,41,59,0.75); }',
		'.dd-m3d-vitals.is-warm { color: #fde68a; background: rgba(120, 53, 15, 0.55); }',
		'.dd-m3d-vitals.is-hot { color: #fecaca; background: rgba(127, 29, 29, 0.65); }',
		'.dd-m3d-actions { display: flex; justify-content: center; gap: 4px; margin-top: 6px; flex-wrap: wrap; }',
		'.dd-m3d-btn {',
		'  border: 1px solid rgba(148, 163, 184, 0.35); background: rgba(30, 41, 59, 0.9); color: #e2e8f0;',
		'  font-size: 10px; font-weight: 700; padding: 2px 7px; border-radius: 6px; cursor: pointer;',
		'}',
		'.dd-m3d-btn:hover { background: rgba(56, 189, 248, 0.22); border-color: rgba(56, 189, 248, 0.6); }',
		'.dd-m3d-btn.is-primary { border-color: rgba(56, 189, 248, 0.6); background: rgba(14, 116, 144, 0.45); color: #e0f2fe; }',
		'.dd-m3d-btn.is-danger { color: #fca5a5; border-color: rgba(248, 113, 113, 0.42); }',
		'.dd-m3d-btn.is-danger:hover { background: rgba(239, 68, 68, 0.25); }',
		'.dd-m3d-cur-dot {',
		'  position: absolute; top: 6px; right: 7px; width: 8px; height: 8px; border-radius: 50%;',
		'  background: #22c55e; box-shadow: 0 0 8px rgba(34, 197, 94, 0.85);',
		'}',
		'.dd-m3d-inspector {',
		'  margin-top: 12px; border-radius: 14px; padding: 14px 16px; position: relative; z-index: 8;',
		'  background: rgba(15, 23, 42, 0.94); border: 1px solid rgba(56, 189, 248, 0.42);',
		'  box-shadow: 0 14px 30px rgba(2, 6, 23, 0.6);',
		'}',
		'.dd-m3d-ins-head { display: flex; justify-content: space-between; align-items: flex-start; gap: 10px; flex-wrap: wrap; border-bottom: 1px solid rgba(148,163,184,0.2); padding-bottom: 8px; }',
		'.dd-m3d-ins-grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(120px, 1fr)); gap: 8px; margin-top: 10px; }',
		'.dd-m3d-stat { background: rgba(30, 41, 59, 0.72); border: 1px solid rgba(148, 163, 184, 0.2); border-radius: 10px; padding: 7px 10px; }',
		'.dd-m3d-stat-k { font-size: 9.5px; color: #94a3b8; font-weight: 700; text-transform: uppercase; }',
		'.dd-m3d-stat-v { font-size: 12.5px; color: #f8fafc; font-weight: 800; margin-top: 2px; }',
		'.dd-m3d-clients { margin-top: 10px; max-height: 180px; overflow-y: auto; border: 1px solid rgba(148,163,184,0.18); border-radius: 10px; padding: 8px 10px; background: rgba(2,6,23,0.45); }',
		'.dd-m3d-client-row { display: flex; justify-content: space-between; gap: 8px; padding: 4px 0; border-top: 1px solid rgba(148,163,184,0.12); font-size: 11px; }',
		'.dd-m3d-gallery { margin-top: 12px; padding-top: 10px; border-top: 1px dashed rgba(148,163,184,0.3); }',
		'.dd-m3d-gal-tools { display: flex; flex-wrap: wrap; gap: 6px; align-items: center; margin-bottom: 8px; }',
		'.dd-m3d-gal-search { flex: 1; min-width: 170px; padding: 5px 10px; border-radius: 8px; border: 1px solid rgba(148,163,184,0.4); background: rgba(2,6,23,0.65); color: #f8fafc; font-size: 12px; }',
		'.dd-m3d-gal-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(120px, 1fr)); gap: 8px; }',
		'.dd-m3d-gal-item {',
		'  display: flex; flex-direction: column; align-items: center; gap: 4px; padding: 8px 6px;',
		'  border-radius: 10px; border: 1px solid rgba(148,163,184,0.24); background: rgba(30,41,59,0.58);',
		'  color: #e2e8f0; cursor: pointer; text-align: center; font-size: 10px; font-weight: 700;',
		'}',
		'.dd-m3d-gal-item:hover { border-color: #38bdf8; background: rgba(14, 116, 144, 0.35); }',
		'.dd-m3d-gal-item.is-active { border-color: #22c55e; background: rgba(20, 83, 45, 0.4); }',
		'.dd-m3d-gal-thumb { width: 76px; height: 56px; object-fit: contain; filter: drop-shadow(0 4px 8px rgba(0,0,0,0.6)); }',
		'.dd-m3d-gal-pager { display: flex; justify-content: center; align-items: center; gap: 8px; margin-top: 8px; font-size: 11px; color: #cbd5e1; }',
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

function formatUptime(sec) {
	var s = Math.max(0, parseInt(sec || 0, 10));
	if (!s) return '—';
	var d = Math.floor(s / 86400);
	var h = Math.floor((s % 86400) / 3600);
	var m = Math.floor((s % 3600) / 60);
	if (d > 0) return d + 'n ' + h + 'g';
	if (h > 0) return h + 'g ' + m + 'p';
	return m + 'p';
}

function parseSignalMetrics(signalStr, tq) {
	var s = String(signalStr || '');
	var isWired = /Dây|wired/i.test(s);
	var rssiMatch = s.match(/-\d{2,3}/);
	var rssi = rssiMatch ? parseInt(rssiMatch[0], 10) : 0;
	var mbpsMatch = s.match(/(\d+)\s*Mbps/i);
	var mbps = mbpsMatch ? parseInt(mbpsMatch[1], 10) : 0;
	var tqVal = Number(tq || 0);
	var hasMetrics = isWired || rssi < 0 || tqVal > 0 || mbps > 0;
	var isWeak = !isWired && ((rssi < 0 && rssi <= -72) || (tqVal > 0 && tqVal < 140));
	var badge = '';
	if (isWired) badge = mbps > 0 ? (mbps + 'M LAN') : 'LAN';
	else if (mbps > 0) badge = mbps + 'M';
	else if (rssi < 0) badge = rssi + 'dBm';
	return { isWired: isWired, rssi: rssi, mbps: mbps, tq: tqVal, hasMetrics: hasMetrics, isWeak: isWeak, badge: badge };
}

function getLinkColor(metrics, isDonor, isActive) {
	if (!isActive) return { stroke: '#ef4444', comet: '#ef4444', dashed: true, width: 2.2 };
	if (isDonor) return { stroke: '#c084fc', comet: '#c084fc', dashed: false, width: 2.8 };
	if (metrics.isWired) return { stroke: '#60a5fa', comet: '#93c5fd', dashed: false, width: 2.6 };
	if (metrics.isWeak) return { stroke: '#f59e0b', comet: '#fbbf24', dashed: true, width: 2.4 };
	if (metrics.tq >= 195) return { stroke: '#10b981', comet: '#6ee7b7', dashed: false, width: 2.6 };
	if (metrics.hasMetrics) return { stroke: '#38bdf8', comet: '#7dd3fc', dashed: false, width: 2.4 };
	return { stroke: '#94a3b8', comet: '#cbd5e1', dashed: true, width: 2.0 };
}

function getThermalClass(vitals) {
	if (!vitals) return '';
	var temp = Number(vitals.temp_c || 0);
	var st = String(vitals.thermal_state || '');
	if (st === 'hot' || temp >= 75) return 'is-hot';
	if (st === 'warm' || temp >= 65) return 'is-warm';
	return '';
}

function rectsOverlap(a, b) {
	return a.x < b.x + b.w && a.x + a.w > b.x && a.y < b.y + b.h && a.y + a.h > b.y;
}

function isRealIpv4(ip) {
	return matcher.isValidIpv4(ip);
}

function displayIp(ip) {
	return isRealIpv4(ip) ? String(ip).trim() : '—';
}

function formatInspectorSub(node, resolved) {
	var imgLabel = (!resolved.isOverride && resolved.matchedBy === 'fallback')
		? 'Hình dự phòng'
		: (resolved.short || 'Router');
	var showSoc = !resolved.isOverride && resolved.socVerified === true && !!resolved.chipset;
	return displayIp(node.ip)
		+ (node.mac ? (' · ' + node.mac) : '')
		+ ' · Hình: ' + imgLabel
		+ (resolved.isOverride ? ' (đã ghim)' : '')
		+ (showSoc ? (' · SoC: ' + resolved.chipset) : '');
}

function formatVitalsCpuTemp(v) {
	if (!v) return '— · —';
	var cpu = (typeof v.cpu_pct === 'number') ? (v.cpu_pct + '%') : '—';
	var temp = (Number(v.temp_c || 0) > 0) ? (v.temp_c + '°C') : '—';
	return cpu + ' · ' + temp;
}

function formatVitalsRamOffload(v) {
	if (!v) return '— · —';
	var ram = (Number(v.mem_avail_mb || 0) > 0) ? (v.mem_avail_mb + ' MB') : '—';
	var off = v.offload ? String(v.offload) : '—';
	return ram + ' · ' + off;
}

function mergeVitalsIdentity(baseBoardName, baseModel, baseName, v, allowLocalFallback, nodeMac) {
	var bn = String(baseBoardName || '').trim();
	var md = String(baseModel || '').trim();
	var nm = String(baseName || '').trim();
	var validV = null;
	if (v && typeof v === 'object') {
		var vMac = String(v._mac || '').trim().toLowerCase();
		var nMac = String(nodeMac || '').trim().toLowerCase();
		if (!vMac || !nMac || vMac === nMac) {
			validV = v;
		}
	}
	if (validV) {
		var vBn = String(validV.board_name || '').trim();
		var vBm = String(validV.board_model || '').trim();
		var vHn = String(validV.hostname || '').trim();
		if (!bn && vBn && !matcher.isGenericOrEmptyLabel(vBn)) bn = vBn;
		if (matcher.isGenericOrEmptyLabel(md) && vBm && !matcher.isGenericOrEmptyLabel(vBm)) md = vBm;
		if (matcher.isGenericOrEmptyLabel(nm) && vHn && !matcher.isGenericOrEmptyLabel(vHn)) nm = vHn;
	}
	return {
		boardName: bn,
		model: md || allowLocalFallback || '',
		name: nm,
		vitals: validV,
		hasVitals: !!validV
	};
}

function normalizeTopology(st, fleetVitals) {
	var vitalsMap = (fleetVitals && typeof fleetVitals === 'object') ? fleetVitals : {};
	if (!st || st.success === false) return { nodes: [], edges: [], floors: [] };

	var role = st.role || 'searching_node';
	var peers = Array.isArray(st.peers) ? st.peers : [];
	var rawLocalIp = isRealIpv4(st.local_ip) ? String(st.local_ip).trim() : '';
	var rawMasterIp = isRealIpv4(st.master_ip) ? String(st.master_ip).trim() : '';
	var currentIp = rawLocalIp || '__local__';
	var masterIp = rawMasterIp || (role === 'node' ? '__master__' : currentIp);
	var isSearching = !!st.searching;
	var isAutoIdle = !!st.auto_idle;
	var isR1Tunnel = !!st.r1_lan_tunnel_active;
	var hasExplicitCfgEn = (st.cfg_enabled !== undefined && st.cfg_enabled !== null);
	var rawCfgEn = hasExplicitCfgEn ? st.cfg_enabled : st.enabled;
	var isCfgOff = (String(st.cfg_mode || '') === 'standalone') ||
		(hasExplicitCfgEn && (rawCfgEn === false || rawCfgEn === 0 || rawCfgEn === '0')) ||
		(!hasExplicitCfgEn && !isAutoIdle && !isR1Tunnel && (rawCfgEn === false || rawCfgEn === 0 || rawCfgEn === '0'));
	var cfgEnabled = !isCfgOff;
	var isEnabled = (cfgEnabled && !isAutoIdle && role !== 'standalone') || isR1Tunnel;

	if (!cfgEnabled && !isR1Tunnel) {
		var saV = vitalsMap[currentIp] || null;
		var saId = mergeVitalsIdentity(st.board_name || '', st.board_model || '', st.local_name || '', saV, 'Router DOANDUY', st.local_mac || '');
		var saNode = {
			ip: currentIp,
			parentIp: '',
			depth: 0,
			isPrimary: false,
			isStandalone: true,
			isCurrent: true,
			isSearching: false,
			isActive: true,
			roleText: 'ROUTER ĐỘC LẬP (KHÔNG MESH)',
			model: saId.model,
			name: saId.name,
			mac: st.local_mac || '',
			boardName: saId.boardName,
			hasVitals: saId.hasVitals,
			isRemoteMaster: false,
			signal: '',
			tq: 0,
			donorSlotId: 0,
			relayAp: false,
			vitals: saId.vitals
		};
		return { nodes: [saNode], edges: [], floors: [[saNode]] };
	}

	if (role === 'searching_node' && peers.length === 0) {
		var selfV = vitalsMap[currentIp] || null;
		var selfId = mergeVitalsIdentity(st.board_name || '', st.board_model || '', st.local_name || '', selfV, 'Router DOANDUY', st.local_mac || '');
		var selfNode = {
			ip: currentIp,
			parentIp: '',
			depth: 0,
			isPrimary: false,
			isCurrent: true,
			isSearching: true,
			isActive: true,
			roleText: 'ĐANG DÒ MESH',
			model: selfId.model,
			name: selfId.name,
			mac: st.local_mac || '',
			boardName: selfId.boardName,
			hasVitals: selfId.hasVitals,
			isRemoteMaster: false,
			signal: '',
			tq: 0,
			donorSlotId: 0,
			relayAp: false,
			vitals: selfId.vitals
		};
		return { nodes: [selfNode], edges: [], floors: [[selfNode]] };
	}

	var rootIp = (role === 'node') ? masterIp : currentIp;
	var isRootRemoteMaster = (role === 'node' && rootIp !== currentIp);
	var rootMac = (role === 'node') ? '' : (st.local_mac || '');
	var rootV = vitalsMap[rootIp] || null;
	var rootId = mergeVitalsIdentity(
		isRootRemoteMaster ? '' : (st.board_name || ''),
		(role === 'node' ? st.master_model : st.board_model) || '',
		(role === 'node' ? st.master_name : st.local_name) || '',
		rootV,
		'Router Chính',
		rootMac
	);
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
		model: rootId.model,
		name: rootId.name,
		mac: rootMac,
		boardName: rootId.boardName,
		hasVitals: rootId.hasVitals,
		isRemoteMaster: isRootRemoteMaster,
		signal: '',
		tq: 0,
		donorSlotId: 0,
		relayAp: false,
		vitals: rootId.vitals
	};

	var sortedPeers = peers.slice().sort(function(a, b) {
		return ipSortKey(a && a.ip) - ipSortKey(b && b.ip);
	});
	sortedPeers.forEach(function(p) {
		if (!p || !p.ip) return;
		var pip = String(p.ip);
		if (pip === rootIp || byIp[pip]) return;
		var pv = vitalsMap[pip] || null;
		var pId = mergeVitalsIdentity(p.board_name || '', p.model || '', p.name || '', pv, 'Router Phụ', p.mac || '');
		byIp[pip] = {
			ip: pip,
			rawParent: p.parent_ip ? String(p.parent_ip) : rootIp,
			hintDepth: Number(p.tier_depth || 1),
			isPrimary: false,
			isCurrent: pip === currentIp,
			isSearching: false,
			isActive: true,
			roleText: 'ROUTER PHỤ',
			model: pId.model,
			name: pId.name,
			mac: p.mac || '',
			boardName: pId.boardName,
			hasVitals: pId.hasVitals,
			isRemoteMaster: false,
			signal: p.signal || '',
			tq: Number(p.tq || 0),
			donorSlotId: Number(p.donor_slot_id || 0),
			relayAp: !!p.relay_ap,
			vitals: pId.vitals
		};
	});

	if (role === 'node' && sortedPeers.length === 0 && currentIp !== rootIp && !byIp[currentIp]) {
		var curV = vitalsMap[currentIp] || null;
		var curId = mergeVitalsIdentity(st.board_name || '', st.board_model || '', st.local_name || '', curV, 'Router Phụ', st.local_mac || '');
		byIp[currentIp] = {
			ip: currentIp,
			rawParent: rootIp,
			hintDepth: 1,
			isPrimary: false,
			isCurrent: true,
			isSearching: false,
			isActive: false,
			roleText: 'ROUTER PHỤ',
			model: curId.model,
			name: curId.name,
			mac: st.local_mac || '',
			boardName: curId.boardName,
			hasVitals: curId.hasVitals,
			isRemoteMaster: false,
			signal: isR1Tunnel ? 'L2 Tunnel (chưa thông)' : 'Chờ kết nối',
			tq: 0,
			donorSlotId: Number(st.donor_slot_id || 0),
			relayAp: false,
			vitals: curId.vitals
		};
	}

	var allIps = Object.keys(byIp);
	for (var i = 0; i < allIps.length; i++) {
		var ip = allIps[i];
		if (ip === rootIp) continue;
		var node = byIp[ip];
		var par = node.rawParent;
		if (!par || par === ip || !byIp[par]) par = rootIp;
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

function getOverrideKeyForNode(node) {
	if (node && node.mac) {
		var cm = matcher.isValidGlobalUnicastMac(node.mac);
		if (cm) return 'mac:' + cm;
	}
	if (node && isRealIpv4(node.ip)) {
		return 'ip:' + String(node.ip).trim();
	}
	return '';
}

function createController(opts) {
	ensureStyles();
	var container = opts && opts.container;
	var onNodeAction = opts && opts.onNodeAction;
	var rpc = (opts && opts.rpc) || {};

	var active = false;
	var destroyed = false;
	var initialized = false;
	var catalogReady = false;
	var nowFn = (opts && typeof opts.nowFn === 'function') ? opts.nowFn : function() { return Date.now(); };
	var telemetryGraceMs = (opts && opts.telemetryGraceMs !== undefined) ? Math.max(0, Number(opts.telemetryGraceMs) || 0) : DEFAULT_TELEMETRY_GRACE_MS;
	var manifest = null;
	var customMeta = Object.create(null);
	var overridesMap = Object.create(null);
	var serverNeg = Object.create(null);
	var assetCache = Object.create(null);
	var assetInflight = Object.create(null);
	var loadQueue = [];
	var activeLoads = 0;
	var discoveryState = Object.create(null);
	var firstSeenFallbackAt = Object.create(null);
	var graceTimers = Object.create(null);
	var nodeGenSeq = 1;
	var lastTopoSig = '';
	var lastEdgeSig = '';
	var lastState = null;
	var lastVitals = null;
	var lastNodesByIp = Object.create(null);
	var domNodes = Object.create(null);
	var currentEdges = [];
	var edgeGeoms = [];
	var particles = [];
	var rafId = 0;
	var layoutRafId = 0;
	var lastFrameTs = 0;
	var resizeObserver = null;
	var reducedMotion = false;
	var zoomScale = 1.0;
	var autoFitZoom = true;
	var maxRowNodes = 1;
	var lastObsW = 0;
	var lastObsH = 0;
	var sceneNatW = 680;
	var sceneNatH = 300;
	var isFsFallback = false;

	// Inspector & Gallery state
	var selectedIp = '';
	var inspectorToken = 0;
	var insRefs = null;
	var overrideSaving = false;
	var galleryOpen = false;
	var galleryPage = 1;
	var galleryCat = 'all';
	var galleryQuery = '';
	var galleryGen = 0;
	var detailsCache = null;
	var detailsCacheTs = 0;
	var detailsInflight = null;

	if (typeof window !== 'undefined' && window.matchMedia) {
		try { reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches; } catch (e) {}
	}

	// HUD Chips
	var chipOnline = E('span', { class: 'dd-m3d-chip is-ok' }, '● 0 Online');
	var chipWeak = E('span', { class: 'dd-m3d-chip is-warn', style: 'display:none;' }, '');
	var chipRadio = E('span', { class: 'dd-m3d-chip is-radio', style: 'display:none;' }, '');
	var hudStatusEl = E('span', { style: 'font-weight: 700; color: #7dd3fc;' }, 'Chế độ 3D Thực Tế');

	var btnZoomOut = E('button', { type: 'button', class: 'dd-m3d-ctrl-btn', title: 'Thu nhỏ', click: function() { stepZoom(-1); } }, '−');
	var lblZoom = E('span', { style: 'font-size:10.5px;font-weight:800;min-width:36px;text-align:center;color:#e2e8f0;' }, '100%');
	var btnZoomIn = E('button', { type: 'button', class: 'dd-m3d-ctrl-btn', title: 'Phóng to', click: function() { stepZoom(1); } }, '+');
	var btnZoomFit = E('button', { type: 'button', class: 'dd-m3d-ctrl-btn is-active', title: 'Tự động co giãn vừa khung màn hình', click: function() { autoFitZoom = true; syncAutoFitBtnUi(); fitZoom(); } }, 'Auto vừa khung');
	var btnFullscreen = E('button', { type: 'button', class: 'dd-m3d-ctrl-btn', title: 'Toàn màn hình NOC', click: function() { toggleFullscreen(); } }, '⛶');

	var canvasEl = E('canvas', { class: 'dd-m3d-canvas' });
	var floorsEl = E('div', { class: 'dd-m3d-floors' });
	var sceneEl = E('div', { class: 'dd-m3d-scene' }, [canvasEl, floorsEl]);
	var zoomWrapEl = E('div', { class: 'dd-m3d-zoomwrap' }, [sceneEl]);
	var scrollerEl = E('div', { class: 'dd-m3d-scroller' }, [zoomWrapEl]);
	var inspectorEl = E('div', { class: 'dd-m3d-inspector', style: 'display: none;' });

	var rootEl = E('div', { class: 'dd-m3d-root' }, [
		E('div', { class: 'dd-m3d-hud-bar' }, [
			E('div', { class: 'dd-m3d-chips' }, [chipOnline, chipWeak, chipRadio, hudStatusEl]),
			E('div', { class: 'dd-m3d-ctrl-bar' }, [btnZoomOut, lblZoom, btnZoomIn, btnZoomFit, btnFullscreen])
		]),
		E('div', { class: 'dd-m3d-legend' }, [
			E('span', {}, [E('span', { class: 'dd-m3d-dot', style: 'background:#60a5fa;' }), 'LAN']),
			E('span', {}, [E('span', { class: 'dd-m3d-dot', style: 'background:#10b981;' }), 'TQ ≥195']),
			E('span', {}, [E('span', { class: 'dd-m3d-dot', style: 'background:#38bdf8;' }), 'TQ 140–194']),
			E('span', {}, [E('span', { class: 'dd-m3d-dot', style: 'background:#f59e0b;' }), 'Sóng yếu']),
			E('span', {}, [E('span', { class: 'dd-m3d-dot', style: 'background:#c084fc;' }), 'Góp 5G']),
			E('span', {}, [E('span', { class: 'dd-m3d-dot', style: 'background:#ef4444;' }), 'Offline'])
		]),
		scrollerEl,
		inspectorEl
	]);

	if (container) container.appendChild(rootEl);

	function clearEl(el) {
		while (el && el.firstChild) el.removeChild(el.firstChild);
	}

	function syncAutoFitBtnUi() {
		btnZoomFit.className = 'dd-m3d-ctrl-btn' + (autoFitZoom ? ' is-active' : '');
	}

	function applyZoomInternal(scale) {
		zoomScale = Math.max(0.35, Math.min(1.25, Number(scale || 1)));
		lblZoom.textContent = Math.round(zoomScale * 100) + '%';
		sceneEl.style.width = sceneNatW + 'px';
		sceneEl.style.transform = zoomScale === 1 ? '' : ('scale(' + zoomScale + ')');
		zoomWrapEl.style.width = Math.round(sceneNatW * zoomScale) + 'px';
		zoomWrapEl.style.height = Math.round(sceneNatH * zoomScale) + 'px';
		if (active && !destroyed) recomputeEdgesAndSize();
	}

	function applyZoom(scale) {
		autoFitZoom = false;
		syncAutoFitBtnUi();
		applyZoomInternal(scale);
	}

	function stepZoom(dir) {
		autoFitZoom = false;
		syncAutoFitBtnUi();
		var curIdx = 6;
		var minDiff = 99;
		for (var i = 0; i < ZOOM_STEPS.length; i++) {
			var d = Math.abs(ZOOM_STEPS[i] - zoomScale);
			if (d < minDiff) { minDiff = d; curIdx = i; }
		}
		var nextIdx = Math.max(0, Math.min(ZOOM_STEPS.length - 1, curIdx + dir));
		applyZoomInternal(ZOOM_STEPS[nextIdx]);
	}

	function fitZoom() {
		var minTopoW = Math.max(680, maxRowNodes * 218 + 40);
		var availW = Math.max(240, (scrollerEl.clientWidth || 720) - 16);
		if (availW >= minTopoW) {
			sceneNatW = Math.max(minTopoW, Math.min(Math.round(availW - 12), Math.max(880, minTopoW + 160)));
		} else {
			sceneNatW = minTopoW;
		}
		sceneEl.style.minWidth = sceneNatW + 'px';
		sceneEl.style.width = sceneNatW + 'px';
		var natH = Math.max(220, sceneEl.offsetHeight || sceneNatH || 300);
		var scaleW = availW / sceneNatW;
		var scaleH = 1.15;
		var isOuterFs = !!(opts && typeof opts.isOuterFullscreen === 'function' && opts.isOuterFullscreen());
		var inAnyFs = isOuterFs || isFsFallback || (typeof document !== 'undefined' && document.fullscreenElement === rootEl);
		if (inAnyFs) {
			var stageBudgetH = (isOuterFs && opts && typeof opts.getFullscreenStageHeight === 'function')
				? Number(opts.getFullscreenStageHeight() || 0)
				: ((typeof window !== 'undefined' && Number(window.innerHeight) > 240) ? Number(window.innerHeight) - 36 : 0);
			if (stageBudgetH > 0) {
				var hudReserve = 78 + (selectedIp ? 210 : 24);
				var availH = Math.max(220, stageBudgetH - hudReserve);
				scaleH = availH / natH;
			}
		}
		var fit = Math.max(0.35, Math.min(1.15, Math.round(Math.min(scaleW, scaleH, 1.15) * 100) / 100));
		applyZoomInternal(fit);
	}

	function syncOuterFullscreenUi(isOn) {
		btnFullscreen.textContent = isOn ? '✕' : '⛶';
	}

	function toggleFullscreen() {
		if (opts && typeof opts.onToggleFullscreen === 'function') {
			opts.onToggleFullscreen();
			return;
		}
		if (typeof document !== 'undefined' && document.fullscreenElement === rootEl) {
			if (document.exitFullscreen) document.exitFullscreen().catch(function() {});
			return;
		}
		if (isFsFallback) {
			isFsFallback = false;
			rootEl.className = 'dd-m3d-root';
			btnFullscreen.textContent = '⛶';
			recomputeEdgesAndSize();
			return;
		}
		if (rootEl.requestFullscreen) {
			rootEl.requestFullscreen().then(function() {
				btnFullscreen.textContent = '✕';
			}).catch(function() {
				isFsFallback = true;
				rootEl.className = 'dd-m3d-root is-fs-fallback';
				btnFullscreen.textContent = '✕';
				recomputeEdgesAndSize();
			});
		} else {
			isFsFallback = true;
			rootEl.className = 'dd-m3d-root is-fs-fallback';
			btnFullscreen.textContent = '✕';
			recomputeEdgesAndSize();
		}
	}

	function onKeyDown(ev) {
		if (!ev || ev.key !== 'Escape') return;
		if (opts && typeof opts.isModalOpen === 'function' && opts.isModalOpen()) return;
		if (isFsFallback) {
			ev._ddMeshHandled = true;
			toggleFullscreen();
		} else if (selectedIp) {
			ev._ddMeshHandled = true;
			closeInspector();
		}
	}

	function onFsChange() {
		if (typeof document !== 'undefined' && document.fullscreenElement === rootEl) {
			btnFullscreen.textContent = '✕';
		} else if (!isFsFallback) {
			btnFullscreen.textContent = '⛶';
		}
		if (active && !destroyed) {
			if (autoFitZoom) fitZoom();
			else recomputeEdgesAndSize();
		}
	}

	function applyImageToNode(ip, dataUrl, isCustomOrPin, slug, expectedGen, priority) {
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
			rec.btnReset.style.display = isCustomOrPin ? 'inline-block' : 'none';
			rec.btnReset.dataset.slug = slug || '';
		}
	}

	function pumpQueue() {
		while (activeLoads < MAX_CONCURRENT_LOADS && loadQueue.length > 0 && !destroyed) {
			var task = loadQueue.shift();
			var allStale = task.staleFns && task.staleFns.length > 0 && task.staleFns.every(function(fn) {
				return typeof fn === 'function' && fn();
			});
			if (allStale) {
				delete assetInflight[task.cacheKey];
				task.resolve('');
				continue;
			}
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

	function enqueueAsset(cacheKey, runner, isStale) {
		if (assetCache[cacheKey]) return Promise.resolve(assetCache[cacheKey]);
		if (assetInflight[cacheKey]) {
			var existing = assetInflight[cacheKey];
			if (existing.task && existing.task.staleFns) existing.task.staleFns.push(isStale || null);
			return existing.promise;
		}
		var taskObj = { cacheKey: cacheKey, run: runner, staleFns: [isStale || null], resolve: null };
		var p = new Promise(function(resolve) {
			taskObj.resolve = resolve;
			loadQueue.push(taskObj);
			pumpQueue();
		});
		assetInflight[cacheKey] = { promise: p, task: taskObj };
		return p;
	}

	function fetchCatalogAsset(assetUrl, id, isStale) {
		var key = 'cat:' + id;
		return enqueueAsset(key, function() {
			return fetch(assetUrl, {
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
		}, isStale);
	}

	function fetchCustomAsset(slug, isStale) {
		var key = 'cust:' + slug;
		return enqueueAsset(key, function() {
			if (!rpc.getIcons) return Promise.resolve('');
			return Promise.resolve(rpc.getIcons(slug)).then(function(res) {
				if (res && res.success === false && (res.code === 'not_found' || res.code === 'corrupt_entry')) {
					delete customMeta[slug];
					delete assetCache[key];
					return '';
				}
				var u = res && res.success && res.dataUrl;
				return SAFE_DATAURL_RX.test(String(u || '')) ? u : '';
			}).catch(function() { return ''; });
		}, isStale);
	}

	function clearGraceTimer(key) {
		if (graceTimers[key]) {
			clearTimeout(graceTimers[key]);
			delete graceTimers[key];
		}
	}

	function clearAllGraceTimers() {
		var ks = Object.keys(graceTimers);
		for (var i = 0; i < ks.length; i++) clearGraceTimer(ks[i]);
	}

	function applySlugResultToMatchingNodes(slug, res, model) {
		var ips = Object.keys(domNodes);
		var anyApplied = false;
		for (var i = 0; i < ips.length; i++) {
			var ip = ips[i];
			var r = domNodes[ip];
			if (!r || r.discoverySlug !== slug) continue;
			if (r.autoBadge) r.autoBadge.style.display = 'none';
			var curNode = lastNodesByIp[ip];
			if (!curNode) continue;
			var curRes = resolveRouterMeta(curNode);
			if (curRes.isOverride || (!curRes.isCustom && curRes.matchedBy !== 'fallback')) continue;
			if (res && res.cutoutOk && res.dataUrl && SAFE_DATAURL_RX.test(res.dataUrl)) {
				applyImageToNode(ip, res.dataUrl, res.savedOk, slug, r.gen, 2);
				anyApplied = true;
			}
		}
		if (res && res.savedOk && res.dataUrl && SAFE_DATAURL_RX.test(res.dataUrl)) {
			customMeta[slug] = { slug: slug, model: model };
			assetCache['cust:' + slug] = res.dataUrl;
		}
		return anyApplied;
	}

	function hasEligibleAutoNodeForSlug(slug) {
		var ips = Object.keys(lastNodesByIp);
		for (var i = 0; i < ips.length; i++) {
			var nd = lastNodesByIp[ips[i]];
			if (!nd) continue;
			var curRes = resolveRouterMeta(nd);
			if (curRes.isOverride || !curRes.needsAutoFetch) continue;
			var ndSlug = matcher.slugifyModel(curRes.discoveryModel || nd.model || '');
			if (ndSlug === slug) return true;
		}
		return false;
	}

	function maybeAutoDiscover(node, resolved, rec, forceManual) {
		var rawModel = forceManual ? (node.model || '') : (resolved.discoveryModel || '');
		if (!forceManual && !resolved.needsAutoFetch) return;
		if (!forceManual && !catalogReady) return;
		var slug = matcher.slugifyModel(rawModel);
		if (!slug) return;
		var gKey = getOverrideKeyForNode(node) || String(node.ip || slug);
		if (!forceManual && !node.hasVitals && telemetryGraceMs > 0) {
			if (!firstSeenFallbackAt[gKey]) firstSeenFallbackAt[gKey] = nowFn();
			var elapsed = nowFn() - firstSeenFallbackAt[gKey];
			if (elapsed < telemetryGraceMs) {
				if (!graceTimers[gKey]) {
					graceTimers[gKey] = setTimeout(function() {
						delete graceTimers[gKey];
						if (active && !destroyed && lastState) update(lastState, lastVitals, false);
					}, Math.max(10, telemetryGraceMs - elapsed));
				}
				return;
			}
		}
		clearGraceTimer(gKey);
		if (!forceManual && cutout.isNegativeCached(slug, serverNeg, nowFn)) return;
		rec.discoverySlug = slug;
		var ds = discoveryState[slug];
		var now = nowFn();
		if (ds && !forceManual) {
			if (ds.status === 'saved' && customMeta[slug]) return;
			if ((ds.status === 'retry' || ds.status === 'neg') && now < ds.retryAt) return;
			if (ds.status === 'inflight') {
				if (rec.autoBadge) rec.autoBadge.style.display = 'inline-block';
				return;
			}
		}
		if (ds && ds.status === 'inflight') return;

		if (rec.autoBadge) rec.autoBadge.style.display = 'inline-block';
		var p = cutout.autoDiscoverAndSave({
			slug: slug,
			model: rawModel,
			serverNeg: serverNeg,
			force: !!forceManual,
			nowFn: nowFn,
			isCancelled: function() { return destroyed || (!forceManual && !hasEligibleAutoNodeForSlug(slug)); },
			rpc: {
				discoverIcon: rpc.discoverIcon,
				saveIcon: rpc.saveIcon
			}
		}).then(function(res) {
			if (destroyed) return;
			var doneNow = nowFn();
			if (res && res.cutoutOk && res.savedOk) {
				delete serverNeg[slug];
				discoveryState[slug] = { status: 'saved', retryAt: 0 };
			} else if (res && res.retryable) {
				discoveryState[slug] = { status: 'retry', retryAt: doneNow + 60000 };
			} else {
				discoveryState[slug] = { status: 'neg', retryAt: doneNow + NEG_STATE_TTL_MS };
			}
			applySlugResultToMatchingNodes(slug, res, rawModel);
			if (selectedIp === node.ip) syncOpenInspectorLive();
		}).catch(function() {
			if (destroyed) return;
			discoveryState[slug] = { status: 'retry', retryAt: nowFn() + 60000 };
			applySlugResultToMatchingNodes(slug, null, rawModel);
		});
		discoveryState[slug] = { status: 'inflight', retryAt: 0, promise: p };
	}

	function resolveOverrideForNode(node) {
		var macKey = '';
		if (node && node.mac) {
			var cm = matcher.isValidGlobalUnicastMac(node.mac);
			if (cm) macKey = 'mac:' + cm;
		}
		var ipKey = (node && isRealIpv4(node.ip)) ? ('ip:' + String(node.ip).trim()) : '';
		var matchedKey = '';
		if (macKey && overridesMap[macKey]) matchedKey = macKey;
		else if (ipKey && overridesMap[ipKey]) matchedKey = ipKey;
		var ov = matchedKey ? overridesMap[matchedKey] : null;
		if (!ov) return null;
		if (ov.type === 'catalog') {
			var devices = (manifest && Array.isArray(manifest.devices)) ? manifest.devices : [];
			var bp = (manifest && manifest.basePath) || '/luci-static/resources/doanduy/routers/';
			for (var i = 0; i < devices.length; i++) {
				if (devices[i].id === ov.id) {
					return {
						id: devices[i].id,
						asset: devices[i].asset || (devices[i].id + '.json'),
						assetUrl: bp + (devices[i].asset || (devices[i].id + '.json')),
						isCustom: false,
						isOverride: true,
						overrideKey: matchedKey,
						title: devices[i].title || devices[i].id,
						short: devices[i].short || devices[i].id,
						category: devices[i].category || 'mesh',
						chipset: devices[i].chipset || '',
						socVerified: false,
						matchedBy: 'manual_override',
						needsAutoFetch: false,
						discoveryModel: ''
					};
				}
			}
		} else if (ov.type === 'custom' && customMeta[ov.id]) {
			return {
				id: ov.id,
				asset: '',
				assetUrl: '',
				isCustom: true,
				isOverride: true,
				overrideKey: matchedKey,
				title: customMeta[ov.id].model || ov.id,
				short: customMeta[ov.id].model || ov.id,
				category: 'custom',
				chipset: '',
				socVerified: false,
				matchedBy: 'manual_override',
				needsAutoFetch: false,
				discoveryModel: ''
			};
		}
		return null;
	}

	function resolveRouterMeta(node) {
		var ov = resolveOverrideForNode(node);
		if (ov) return ov;
		return matcher.resolveRouter({
			board_name: node.boardName,
			model: node.model,
			name: node.name,
			mac: node.mac,
			isRemoteMaster: node.isRemoteMaster,
			has5G: /5g|cpe|zx7981|rm520/i.test(node.model || '')
		}, manifest || { devices: [] }, customMeta);
	}

	function initCatalogOnce() {
		if (initialized) return Promise.resolve();
		initialized = true;
		hudStatusEl.textContent = 'Đang tải thư viện mẫu Router...';
		var pManifest = fetch(MANIFEST_URL, { credentials: 'same-origin', cache: 'default' })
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
				overridesMap = (custRes.overrides && typeof custRes.overrides === 'object') ? custRes.overrides : Object.create(null);
			}
			catalogReady = true;
			var count = Array.isArray(manifest.devices) ? manifest.devices.length : 0;
			hudStatusEl.textContent = count > 0
				? ('Kho ' + count + ' mẫu thật • Bấm Router để xem Client / Đổi hình')
				: 'Chế độ 3D Thực Tế (dùng biểu tượng dự phòng)';
			if (lastState && active) update(lastState, lastVitals, true);
			if (selectedIp) renderInspector();
		});
	}

	function fetchDetailsCached(force) {
		if (!rpc.getDetails) return Promise.resolve(null);
		var now = Date.now();
		if (!force && detailsCache && (now - detailsCacheTs) < DETAILS_CACHE_MS) {
			return Promise.resolve(detailsCache);
		}
		if (detailsInflight) return detailsInflight;
		detailsInflight = Promise.resolve(rpc.getDetails()).then(function(res) {
			detailsInflight = null;
			if (res && res.success !== false) {
				detailsCache = res;
				detailsCacheTs = Date.now();
			}
			return detailsCache;
		}, function() {
			detailsInflight = null;
			return null;
		});
		return detailsInflight;
	}

	function getGalleryItems() {
		var list = [];
		var q = String(galleryQuery || '').trim().toLowerCase();
		var devices = (manifest && Array.isArray(manifest.devices)) ? manifest.devices : [];
		var bp = (manifest && manifest.basePath) || '/luci-static/resources/doanduy/routers/';

		if (galleryCat === 'all' || galleryCat === 'custom') {
			Object.keys(customMeta).sort().forEach(function(slug) {
				var cm = customMeta[slug];
				var label = (cm && cm.model) || slug;
				if (q && label.toLowerCase().indexOf(q) === -1 && slug.toLowerCase().indexOf(q) === -1) return;
				list.push({ id: slug, title: label, short: label, isCustom: true, assetUrl: '', category: 'custom' });
			});
		}
		if (galleryCat !== 'custom') {
			for (var i = 0; i < devices.length; i++) {
				var d = devices[i];
				var cat = d.category || 'mesh';
				if (galleryCat === 'wifi' && cat !== 'mesh' && cat !== 'gaming') continue;
				if (galleryCat === 'cpe5g' && cat !== 'cpe5g') continue;
				if (galleryCat === 'isp' && cat !== 'isp') continue;
				if (galleryCat === 'enterprise' && cat !== 'enterprise') continue;
				var hay = (String(d.title || '') + ' ' + String(d.short || '') + ' ' + String(d.chipset || '') + ' ' + String(d.id || '')).toLowerCase();
				if (q && hay.indexOf(q) === -1) continue;
				list.push({
					id: d.id,
					title: d.title || d.id,
					short: d.short || d.id,
					isCustom: false,
					assetUrl: bp + (d.asset || (d.id + '.json')),
					category: cat
				});
			}
		}
		return list;
	}

	function closeInspector() {
		selectedIp = '';
		galleryOpen = false;
		insRefs = null;
		inspectorToken++;
		galleryGen++;
		inspectorEl.style.display = 'none';
		clearEl(inspectorEl);
		var ips = Object.keys(domNodes);
		for (var i = 0; i < ips.length; i++) {
			var r = domNodes[ips[i]];
			if (r && r.el) r.el.className = r.el.className.replace(/\bis-selected\b/g, '').replace(/\s+/g, ' ').trim();
		}
	}

	function formatOverrideError(code) {
		var c = String(code || '');
		if (c === 'low_flash_space') return 'Không đủ bộ nhớ Flash để lưu ảnh ghim (< 2 MB trống).';
		if (c === 'busy') return 'Hệ thống đang lưu ảnh khác, vui lòng thử lại.';
		if (c === 'bad_override_key') return 'Khóa MAC/IP không hợp lệ để ghim ảnh.';
		if (c === 'unknown_catalog_id') return 'Mẫu router không tồn tại trong thư viện.';
		if (c === 'missing_custom_icon') return 'Ảnh AUTO đã bị dọn khỏi bộ nhớ đệm.';
		if (c === 'override_quota_exceeded') return 'Danh sách ảnh ghim đã đầy giới hạn.';
		return 'Không lưu được ảnh ghim' + (c ? (' (' + c + ')') : '') + '.';
	}

	function setInspectorMessage(msg, isError) {
		if (!insRefs || !insRefs.msgEl) return;
		insRefs.msgEl.textContent = msg || '';
		insRefs.msgEl.style.display = msg ? 'block' : 'none';
		insRefs.msgEl.style.color = isError ? '#fecaca' : '#86efac';
		insRefs.msgEl.style.borderColor = isError ? 'rgba(248,113,113,0.45)' : 'rgba(34,197,94,0.35)';
		insRefs.msgEl.style.background = isError ? 'rgba(127,29,29,0.5)' : 'rgba(20,83,45,0.4)';
	}

	function renderClientsIntoBox(clientsBox, ip, det) {
		if (!clientsBox) return;
		clearEl(clientsBox);
		if (!isRealIpv4(ip)) {
			clientsBox.appendChild(E('div', { style: 'font-size:11px;font-weight:800;color:#e2e8f0;margin-bottom:4px;' }, ['📱 Thiết bị kết nối']));
			clientsBox.appendChild(E('div', { style: 'font-size:11px;color:#94a3b8;' }, 'Chưa có IP thực của Node để tra cứu client.'));
			return;
		}
		var groups = (det && Array.isArray(det.node_hosts)) ? det.node_hosts : [];
		var found = null;
		for (var gi = 0; gi < groups.length; gi++) {
			if (groups[gi] && groups[gi].ip === ip) { found = groups[gi]; break; }
		}
		var hs = (found && Array.isArray(found.hosts)) ? found.hosts : [];
		clientsBox.appendChild(E('div', { style: 'font-size:11px;font-weight:800;color:#e2e8f0;margin-bottom:4px;' }, ['📱 Thiết bị kết nối (' + hs.length + ')']));
		if (hs.length === 0) {
			clientsBox.appendChild(E('div', { style: 'font-size:11px;color:#94a3b8;' }, 'Không ghi nhận client DHCP trên Node này.'));
		} else {
			for (var hi = 0; hi < hs.length; hi++) {
				var h = hs[hi];
				clientsBox.appendChild(E('div', { class: 'dd-m3d-client-row' }, [
					E('span', { style: 'font-weight:700;color:#f8fafc;' }, [(h.online ? '🟢 ' : '⚪ ') + (h.name || 'Thiết bị')]),
					E('span', { style: 'font-family:monospace;color:#94a3b8;' }, [(h.ip || '') + (h.mac ? (' · ' + h.mac) : '')])
				]));
			}
		}
	}

	function syncOpenInspectorLive() {
		if (!selectedIp) return;
		var node = lastNodesByIp[selectedIp];
		if (!node) {
			closeInspector();
			return;
		}
		if (!insRefs || insRefs.ip !== selectedIp) {
			renderInspector();
			return;
		}
		var resolved = resolveRouterMeta(node);
		var v = node.vitals || {};
		var metrics = parseSignalMetrics(node.signal, node.tq);
		insRefs.titleEl.textContent = node.model + ' — ' + node.roleText;
		insRefs.subEl.textContent = formatInspectorSub(node, resolved);
		insRefs.cpuEl.textContent = formatVitalsCpuTemp(node.vitals);
		insRefs.ramEl.textContent = formatVitalsRamOffload(node.vitals);
		insRefs.upEl.textContent = formatUptime(v.uptime_s);
		insRefs.bhEl.textContent = node.isPrimary ? 'Router Chính' : ((metrics.badge || node.signal || '—') + (metrics.tq > 0 ? (' · TQ ' + metrics.tq) : ''));
		if (rpc.getDetails && (!detailsCache || (Date.now() - detailsCacheTs) >= DETAILS_CACHE_MS) && !detailsInflight) {
			var myTok = inspectorToken;
			var myIp = node.ip;
			fetchDetailsCached(false).then(function(det) {
				if (destroyed || myTok !== inspectorToken || selectedIp !== myIp || !insRefs || insRefs.ip !== myIp) return;
				renderClientsIntoBox(insRefs.clientsBox, myIp, det);
			});
		}
	}

	function openInspector(ip) {
		if (!lastNodesByIp[ip]) return;
		selectedIp = ip;
		galleryOpen = false;
		galleryPage = 1;
		inspectorToken++;
		var ips = Object.keys(domNodes);
		for (var i = 0; i < ips.length; i++) {
			var r = domNodes[ips[i]];
			if (!r || !r.el) continue;
			var clean = r.el.className.replace(/\bis-selected\b/g, '').replace(/\s+/g, ' ').trim();
			r.el.className = (ips[i] === ip) ? (clean + ' is-selected') : clean;
		}
		renderInspector();
	}

	function applyOverride(node, targetType, targetId, explicitKey) {
		if (!rpc.setIconOverride || !node || overrideSaving) return;
		var key = (targetType === 'reset' && explicitKey) ? explicitKey : getOverrideKeyForNode(node);
		if (!key) {
			setInspectorMessage(formatOverrideError('bad_override_key'), true);
			return;
		}
		overrideSaving = true;
		setInspectorMessage('Đang lưu thay đổi...', false);
		Promise.resolve(rpc.setIconOverride(key, targetType, targetId)).then(function(res) {
			overrideSaving = false;
			if (destroyed) return;
			if (!res || res.success !== true) {
				var errMsg = formatOverrideError(res && res.code);
				setInspectorMessage(errMsg, true);
				hudStatusEl.textContent = errMsg;
				return;
			}
			if (res.overrides && typeof res.overrides === 'object') {
				overridesMap = res.overrides;
			} else if (targetType === 'reset') {
				delete overridesMap[key];
			} else {
				overridesMap[key] = { type: targetType, id: targetId, updated_at: Math.floor(Date.now() / 1000) };
			}
			if (lastState) update(lastState, lastVitals, true);
			if (selectedIp === node.ip) renderInspector();
		}).catch(function() {
			overrideSaving = false;
			if (destroyed) return;
			var errMsg = formatOverrideError('rpc_error');
			setInspectorMessage(errMsg, true);
			hudStatusEl.textContent = errMsg;
		});
	}

	function renderInspector() {
		clearEl(inspectorEl);
		var node = lastNodesByIp[selectedIp];
		if (!node) {
			insRefs = null;
			inspectorEl.style.display = 'none';
			return;
		}
		inspectorEl.style.display = 'block';
		var myTok = ++inspectorToken;
		var resolved = resolveRouterMeta(node);
		var v = node.vitals || {};
		var metrics = parseSignalMetrics(node.signal, node.tq);

		var btnClose = E('button', { type: 'button', class: 'dd-m3d-ctrl-btn', click: closeInspector }, '✕ Đóng');
		var btnToggleGallery = E('button', {
			type: 'button', class: 'dd-m3d-btn is-primary',
			click: function() {
				galleryOpen = !galleryOpen;
				galleryPage = 1;
				renderInspector();
			}
		}, galleryOpen ? 'Thu gọn Galeri' : ('🎨 Đổi hình (' + ((manifest && manifest.devices && manifest.devices.length) || 0) + ' mẫu)'));

		var btnAuto = E('button', {
			type: 'button', class: 'dd-m3d-btn',
			click: function() {
				var liveNode = lastNodesByIp[node.ip] || node;
				var liveRes = resolveRouterMeta(liveNode);
				var rec = domNodes[liveNode.ip];
				if (rec) maybeAutoDiscover(liveNode, liveRes, rec, true);
			}
		}, '🔍 Tìm ảnh AUTO');

		var childrenHead = [btnToggleGallery];
		if (rpc.discoverIcon && rpc.saveIcon) childrenHead.push(btnAuto);
		if (resolved.isOverride && rpc.setIconOverride) {
			childrenHead.push(E('button', {
				type: 'button', class: 'dd-m3d-btn is-danger',
				click: function() {
					var liveNode = lastNodesByIp[node.ip] || node;
					var liveRes = resolveRouterMeta(liveNode);
					applyOverride(liveNode, 'reset', '', liveRes.overrideKey || resolved.overrideKey);
				}
			}, '↺ Mặc định'));
		}

		var titleEl = E('div', { style: 'font-size:14px;font-weight:900;color:#f8fafc;' }, [node.model + ' — ' + node.roleText]);
		var subEl = E('div', { style: 'font-size:11px;color:#7dd3fc;font-family:monospace;margin-top:2px;' }, [
			formatInspectorSub(node, resolved)
		]);
		var msgEl = E('div', { class: 'dd-m3d-ins-msg', style: 'display:none;margin-top:8px;padding:6px 10px;border-radius:8px;border:1px solid rgba(248,113,113,0.45);font-size:11px;font-weight:700;' });

		inspectorEl.appendChild(E('div', { class: 'dd-m3d-ins-head' }, [
			E('div', {}, [titleEl, subEl]),
			E('div', { style: 'display:flex;gap:5px;flex-wrap:wrap;align-items:center;' }, childrenHead.concat([btnClose]))
		]));
		inspectorEl.appendChild(msgEl);

		var cpuEl = E('div', { class: 'dd-m3d-stat-v' }, [formatVitalsCpuTemp(node.vitals)]);
		var ramEl = E('div', { class: 'dd-m3d-stat-v' }, [formatVitalsRamOffload(node.vitals)]);
		var upEl = E('div', { class: 'dd-m3d-stat-v' }, [formatUptime(v.uptime_s)]);
		var bhEl = E('div', { class: 'dd-m3d-stat-v' }, [node.isPrimary ? 'Router Chính' : ((metrics.badge || node.signal || '—') + (metrics.tq > 0 ? (' · TQ ' + metrics.tq) : ''))]);

		inspectorEl.appendChild(E('div', { class: 'dd-m3d-ins-grid' }, [
			E('div', { class: 'dd-m3d-stat' }, [E('div', { class: 'dd-m3d-stat-k' }, 'CPU / Nhiệt'), cpuEl]),
			E('div', { class: 'dd-m3d-stat' }, [E('div', { class: 'dd-m3d-stat-k' }, 'RAM trống / Offload'), ramEl]),
			E('div', { class: 'dd-m3d-stat' }, [E('div', { class: 'dd-m3d-stat-k' }, 'Uptime'), upEl]),
			E('div', { class: 'dd-m3d-stat' }, [E('div', { class: 'dd-m3d-stat-k' }, 'Backhaul'), bhEl])
		]));

		// Per-node clients (loaded lazily from existing getDetails RPC)
		var clientsBox = E('div', { class: 'dd-m3d-clients' }, [
			E('div', { style: 'font-size:11px;font-weight:800;color:#cbd5e1;margin-bottom:4px;' }, '📱 Thiết bị đang kết nối vào Node này...'),
			E('div', { style: 'font-size:11px;color:#94a3b8;' }, rpc.getDetails ? 'Đang tải danh sách thiết bị...' : 'Chưa kết nối RPC chi tiết.')
		]);
		inspectorEl.appendChild(clientsBox);

		insRefs = { ip: node.ip, titleEl: titleEl, subEl: subEl, cpuEl: cpuEl, ramEl: ramEl, upEl: upEl, bhEl: bhEl, clientsBox: clientsBox, msgEl: msgEl };

		if (rpc.getDetails) {
			fetchDetailsCached(false).then(function(det) {
				if (destroyed || myTok !== inspectorToken || selectedIp !== node.ip) return;
				renderClientsIntoBox(clientsBox, node.ip, det);
			});
		}

		// Paginated Hardware Picker Gallery (16 items/page, lazy thumbnail queue)
		if (galleryOpen) {
			var myGalGen = ++galleryGen;
			var items = getGalleryItems();
			var totalPages = Math.max(1, Math.ceil(items.length / GALLERY_PAGE_SIZE));
			if (galleryPage > totalPages) galleryPage = totalPages;
			var startIdx = (galleryPage - 1) * GALLERY_PAGE_SIZE;
			var slice = items.slice(startIdx, startIdx + GALLERY_PAGE_SIZE);

			var searchInp = E('input', {
				type: 'text', class: 'dd-m3d-gal-search',
				placeholder: '🔍 Tìm model (VD: F670Y, BE96U, NR5101, R6S, N100...)',
				value: galleryQuery
			});
			searchInp.addEventListener('input', function() {
				galleryQuery = searchInp.value || '';
				galleryPage = 1;
				renderGalleryOnly();
			});

			var catDefs = [
				['all', 'Tất cả'], ['wifi', 'Wi-Fi 6/7'], ['cpe5g', '5G CPE'],
				['isp', 'ISP VN'], ['enterprise', 'Enterprise/SBC'], ['custom', 'AUTO']
			];
			var toolsRow = E('div', { class: 'dd-m3d-gal-tools' }, [searchInp]);
			catDefs.forEach(function(cd) {
				toolsRow.appendChild(E('button', {
					type: 'button',
					class: 'dd-m3d-btn' + (galleryCat === cd[0] ? ' is-primary' : ''),
					click: function() { galleryCat = cd[0]; galleryPage = 1; renderInspector(); }
				}, cd[1]));
			});

			var galGrid = E('div', { class: 'dd-m3d-gal-grid' });
			var galPager = E('div', { class: 'dd-m3d-gal-pager' });
			var galWrap = E('div', { class: 'dd-m3d-gallery' }, [toolsRow, galGrid, galPager]);
			inspectorEl.appendChild(galWrap);

			function renderGalleryOnly() {
				var gGen = ++galleryGen;
				clearEl(galGrid);
				clearEl(galPager);
				var all = getGalleryItems();
				var tp = Math.max(1, Math.ceil(all.length / GALLERY_PAGE_SIZE));
				if (galleryPage > tp) galleryPage = tp;
				var stI = (galleryPage - 1) * GALLERY_PAGE_SIZE;
				var pageItems = all.slice(stI, stI + GALLERY_PAGE_SIZE);
				var staleFn = function() { return destroyed || !galleryOpen || gGen !== galleryGen; };

				pageItems.forEach(function(it) {
					var thumb = E('img', { class: 'dd-m3d-gal-thumb', alt: it.short, style: 'display:none;' });
					var ph = E('div', { style: 'width:76px;height:56px;display:flex;align-items:center;justify-content:center;font-size:9.5px;color:#64748b;border:1px dashed rgba(148,163,184,0.3);border-radius:6px;' }, [it.short]);
					var isCur = (resolved.id === it.id && !!resolved.isCustom === !!it.isCustom);
					var btn = E('button', {
						type: 'button',
						class: 'dd-m3d-gal-item' + (isCur ? ' is-active' : ''),
						title: it.title,
						click: function() {
							var liveNode = lastNodesByIp[selectedIp || node.ip] || node;
							applyOverride(liveNode, it.isCustom ? 'custom' : 'catalog', it.id);
						}
					}, [ph, thumb, E('span', {}, [it.short])]);
					galGrid.appendChild(btn);

					var loader = it.isCustom
						? fetchCustomAsset(it.id, staleFn)
						: fetchCatalogAsset(it.assetUrl, it.id, staleFn);
					loader.then(function(u) {
						if (staleFn() || !SAFE_DATAURL_RX.test(String(u || ''))) return;
						thumb.src = u;
						thumb.style.display = 'block';
						ph.style.display = 'none';
					});
				});

				galPager.appendChild(E('button', {
					type: 'button', class: 'dd-m3d-btn', disabled: galleryPage <= 1,
					click: function() { if (galleryPage > 1) { galleryPage--; renderGalleryOnly(); } }
				}, '◀ Trước'));
				galPager.appendChild(E('span', {}, ['Trang ' + galleryPage + '/' + tp + ' (' + all.length + ' mẫu)']));
				galPager.appendChild(E('button', {
					type: 'button', class: 'dd-m3d-btn', disabled: galleryPage >= tp,
					click: function() { if (galleryPage < tp) { galleryPage++; renderGalleryOnly(); } }
				}, 'Sau ▶'));
			}

			if (myGalGen === galleryGen) renderGalleryOnly();
		}
	}

	function recomputeEdgesAndSize() {
		if (!sceneEl.isConnected) return;
		var sRect = sceneEl.getBoundingClientRect();
		if (sRect.width < 10 || sRect.height < 10) return;

		var natW = Math.max(680, sceneNatW || 680);
		var natH = Math.max(200, sceneEl.offsetHeight || (sRect.height / zoomScale));
		sceneNatW = Math.round(natW);
		sceneNatH = Math.round(natH);
		if (sceneEl.style.width !== (sceneNatW + 'px')) sceneEl.style.width = sceneNatW + 'px';
		zoomWrapEl.style.width = Math.round(sceneNatW * zoomScale) + 'px';
		zoomWrapEl.style.height = Math.round(sceneNatH * zoomScale) + 'px';

		var dpr = Math.min((typeof window !== 'undefined' && window.devicePixelRatio) || 1, 2);
		var targetW = Math.round(natW * dpr);
		var targetH = Math.round(natH * dpr);
		if (canvasEl.width !== targetW || canvasEl.height !== targetH) {
			canvasEl.width = targetW;
			canvasEl.height = targetH;
		}

		// Collect card/pedestal rects for collision-free pill placement
		var obstacles = [];
		var nKeys = Object.keys(domNodes);
		for (var ok = 0; ok < nKeys.length; ok++) {
			var nr = domNodes[nKeys[ok]];
			if (nr && nr.el && nr.el.getBoundingClientRect) {
				var er = nr.el.getBoundingClientRect();
				obstacles.push({
					x: (er.left - sRect.left) / zoomScale,
					y: (er.top - sRect.top) / zoomScale,
					w: er.width / zoomScale,
					h: er.height / zoomScale
				});
			}
		}

		edgeGeoms = [];
		var drawnPills = [];
		for (var i = 0; i < currentEdges.length; i++) {
			var e = currentEdges[i];
			var srcRec = domNodes[e.from];
			var dstRec = domNodes[e.to];
			if (!srcRec || !dstRec || !srcRec.pedestal || !dstRec.pedestal) continue;
			var r1 = srcRec.pedestal.getBoundingClientRect();
			var r2 = dstRec.pedestal.getBoundingClientRect();
			var x1 = (r1.left + r1.width * 0.5 - sRect.left) / zoomScale;
			var y1 = (r1.bottom - sRect.top) / zoomScale - 16;
			var x2 = (r2.left + r2.width * 0.5 - sRect.left) / zoomScale;
			var y2 = (r2.top + r2.height * 0.5 - sRect.top) / zoomScale + 14;
			var dy = Math.max(46, Math.abs(y2 - y1) * 0.55);
			var metrics = parseSignalMetrics(e.signal, e.tq);
			var lc = getLinkColor(metrics, e.donorSlotId > 0, e.isActive !== false);
			var label = e.donorSlotId > 0 ? ('5G #' + e.donorSlotId + (metrics.badge ? (' · ' + metrics.badge) : '')) : metrics.badge;

			var geom = {
				x1: x1, y1: y1, cx1: x1, cy1: y1 + dy,
				cx2: x2, cy2: y2 - dy, x2: x2, y2: y2,
				stroke: lc.stroke, comet: lc.comet, dashed: lc.dashed, lineWidth: lc.width,
				isDonor: e.donorSlotId > 0,
				isActive: e.isActive !== false,
				label: label,
				drawLabel: false,
				speed: metrics.isWired ? 0.55 : Math.max(0.18, Math.min(0.62, (metrics.mbps || 800) / 5000 + 0.16))
			};

			if (label) {
				var mx = 0.125 * x1 + 0.375 * geom.cx1 + 0.375 * geom.cx2 + 0.125 * x2;
				var my = 0.125 * y1 + 0.375 * geom.cy1 + 0.375 * geom.cy2 + 0.125 * y2;
				var pw = Math.max(42, label.length * 6.4 + 14);
				var ph = 18;
				var pRect = { x: mx - pw / 2, y: my - ph / 2, w: pw, h: ph };
				var hit = false;
				for (var oi = 0; oi < obstacles.length; oi++) {
					if (rectsOverlap(pRect, obstacles[oi])) { hit = true; break; }
				}
				if (!hit) {
					for (var dpi = 0; dpi < drawnPills.length; dpi++) {
						if (rectsOverlap(pRect, drawnPills[dpi])) { hit = true; break; }
					}
				}
				if (!hit) {
					geom.drawLabel = true;
					geom.lx = mx;
					geom.ly = my;
					geom.lw = pw;
					geom.lh = ph;
					drawnPills.push(pRect);
				}
			}
			edgeGeoms.push(geom);
		}

		particles = [];
		for (var gi = 0; gi < edgeGeoms.length; gi++) {
			var g = edgeGeoms[gi];
			if (!g.isActive) continue;
			particles.push({ edge: gi, t: Math.random(), dir: 1, color: g.isDonor ? '#38bdf8' : g.comet });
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
			if (g.dashed) ctx.setLineDash([6, 5]);
			ctx.strokeStyle = g.stroke;
			ctx.lineWidth = g.lineWidth;
			ctx.globalAlpha = g.isActive ? 0.78 : 0.48;
			if (g.isActive && !g.dashed) {
				ctx.shadowColor = g.stroke;
				ctx.shadowBlur = 7;
			}
			ctx.stroke();

			// Inter-floor target landing halo ring
			if (g.isActive) {
				ctx.setLineDash([]);
				ctx.globalAlpha = 0.42;
				ctx.beginPath();
				ctx.ellipse(g.x2, g.y2, 16, 5, 0, 0, Math.PI * 2);
				ctx.strokeStyle = g.stroke;
				ctx.lineWidth = 1.6;
				ctx.stroke();
			}
			ctx.restore();
		}

		// Collision-checked mid-curve link speed pills
		for (var li = 0; li < edgeGeoms.length; li++) {
			var lg = edgeGeoms[li];
			if (!lg.drawLabel) continue;
			ctx.save();
			var x = lg.lx - lg.lw / 2, y = lg.ly - lg.lh / 2, r = 9;
			ctx.beginPath();
			if (ctx.roundRect) ctx.roundRect(x, y, lg.lw, lg.lh, r);
			else ctx.rect(x, y, lg.lw, lg.lh);
			ctx.fillStyle = 'rgba(2, 6, 23, 0.88)';
			ctx.fill();
			ctx.strokeStyle = lg.stroke;
			ctx.lineWidth = 1;
			ctx.stroke();
			ctx.fillStyle = '#f8fafc';
			ctx.font = 'bold 10px monospace';
			ctx.textAlign = 'center';
			ctx.textBaseline = 'middle';
			ctx.fillText(lg.label, lg.lx, lg.ly + 0.5);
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
		if (typeof requestAnimationFrame === 'function') rafId = requestAnimationFrame(tick);
	}

	function ensureLoop() {
		if (!canAnimate() || rafId || typeof requestAnimationFrame !== 'function') return;
		rafId = requestAnimationFrame(tick);
	}

	function formatVitalsText(v) {
		if (!v) return '';
		var parts = [];
		if (typeof v.cpu_pct === 'number') parts.push('CPU ' + v.cpu_pct + '%');
		if (Number(v.temp_c || 0) > 0) parts.push(v.temp_c + '°C');
		if (Number(v.mem_avail_mb || 0) > 0) parts.push(v.mem_avail_mb + 'MB');
		if (v.offload) parts.push(String(v.offload));
		return parts.join(' · ');
	}

	function updateHudChips(st, nodes) {
		var onlineCount = 0;
		var weakCount = 0;
		for (var i = 0; i < nodes.length; i++) {
			if (nodes[i].isActive !== false) onlineCount++;
			var m = parseSignalMetrics(nodes[i].signal, nodes[i].tq);
			if (m.isWeak) weakCount++;
		}
		chipOnline.textContent = '● ' + onlineCount + '/' + nodes.length + ' Online';
		if (weakCount > 0) {
			chipWeak.textContent = '⚠ ' + weakCount + ' sóng yếu';
			chipWeak.style.display = 'inline-flex';
		} else {
			chipWeak.style.display = 'none';
		}
		var chan = st && st.channel ? String(st.channel) : '';
		var htm = st && st.htmode ? String(st.htmode) : '';
		if (chan || htm) {
			chipRadio.textContent = '📡 ' + (chan ? ('CH' + chan) : '') + (chan && htm ? ' · ' : '') + htm;
			chipRadio.style.display = 'inline-flex';
		} else {
			chipRadio.style.display = 'none';
		}
	}

	function buildNodeElement(node, resolved) {
		var thermalCls = getThermalClass(node.vitals);
		var baseCls = ['dd-m3d-node'];
		if (node.isPrimary) baseCls.push('is-main');
		if (node.relayAp && !node.isPrimary) baseCls.push('is-relay');
		if (node.donorSlotId > 0) baseCls.push('is-donor');
		if (!node.isActive) baseCls.push('is-offline');
		var fullCls = baseCls.slice();
		if (thermalCls) fullCls.push(thermalCls);
		if (selectedIp === node.ip) fullCls.push('is-selected');

		var img = E('img', { class: 'dd-m3d-img', alt: node.model || 'Router', style: 'display: none;' });
		var phLabel = (!resolved.isOverride && resolved.matchedBy === 'fallback') ? (node.model || 'Router') : (resolved.short || 'Router');
		var ph = E('div', { class: 'dd-m3d-img-ph' }, [phLabel]);
		var pedestalChildren = [E('div', { class: 'dd-m3d-ring' }), ph, img];
		if (node.isSearching) pedestalChildren.push(E('div', { class: 'dd-m3d-pulse' }));
		var pedestal = E('div', {
			class: 'dd-m3d-pedestal',
			title: 'Bấm để xem Client & đổi mẫu Router',
			click: function() { openInspector(node.ip); }
		}, pedestalChildren);

		var realIp = isRealIpv4(node.ip) ? node.ip : '';
		var safeUrl = (!node.isCurrent && realIp && SAFE_HTTP_URL_RX.test('http://' + realIp)) ? ('http://' + realIp) : '';
		var ipEl = safeUrl
			? E('a', { class: 'dd-m3d-ip', href: safeUrl, target: '_blank', rel: 'noopener noreferrer' }, [realIp + ' ↗'])
			: E('div', { class: 'dd-m3d-ip' }, [displayIp(node.ip)]);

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
			resolved.isOverride ? E('span', { class: 'dd-m3d-tag is-pin' }, ['Đã ghim']) : E('span', { style: 'display:none;' }),
			autoBadge
		]);

		var vText = formatVitalsText(node.vitals);
		var vitalsEl = E('div', {
			class: 'dd-m3d-vitals' + (thermalCls ? (' ' + thermalCls) : ''),
			style: vText ? '' : 'display: none;'
		}, [vText]);

		var btnReset = E('button', {
			type: 'button', class: 'dd-m3d-btn',
			title: 'Xóa ảnh đã ghim / AUTO để quay về mặc định',
			style: (resolved.isCustom || resolved.isOverride) ? '' : 'display: none;',
			click: function() {
				if (resolved.isOverride && rpc.setIconOverride) {
					applyOverride(node, 'reset', '', resolved.overrideKey);
					return;
				}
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

		var actionBtns = [
			E('button', {
				type: 'button', class: 'dd-m3d-btn is-primary',
				title: 'Xem thiết bị kết nối & đổi hình Router',
				click: function() { openInspector(node.ip); }
			}, ['🔍'])
		];
		if (onNodeAction && realIp) {
			actionBtns.push(E('button', {
				type: 'button', class: 'dd-m3d-btn',
				title: 'Nháy đèn LED 15 giây để nhận diện vị trí router',
				click: function() { onNodeAction(realIp, 'locate_led'); }
			}, ['💡 Đèn']));
			if (!node.isPrimary && !node.isStandalone && !node.isSearching) {
				actionBtns.push(E('button', {
					type: 'button', class: 'dd-m3d-btn is-danger',
					title: 'Khởi động lại riêng Node phụ này',
					click: function() {
						if (confirm('Khởi động lại Node phụ ' + realIp + '?')) onNodeAction(realIp, 'reboot');
					}
				}, ['🔄']));
			}
		}
		if (rpc.deleteIcon || rpc.setIconOverride) actionBtns.push(btnReset);

		var card = E('div', { class: 'dd-m3d-card' }, [
			node.isCurrent ? E('span', { class: 'dd-m3d-cur-dot', title: 'Thiết bị đang mở trình duyệt' }) : E('span', { style: 'display:none;' }),
			E('div', { class: 'dd-m3d-role' }, [node.roleText]),
			E('div', { class: 'dd-m3d-model' }, [node.model]),
			ipEl,
			sigEl,
			tagsEl,
			vitalsEl,
			E('div', { class: 'dd-m3d-actions' }, actionBtns)
		]);

		return {
			el: E('div', { class: fullCls.join(' ') }, [pedestal, card]),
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

	function startImageLoad(node, resolved, rec) {
		var capturedGen = rec.gen;
		var pri = resolved.isOverride ? 4 : (resolved.isCustom ? 3 : 1);
		if (resolved.isCustom) {
			fetchCustomAsset(resolved.id).then(function(u) {
				if (destroyed || rec.gen !== capturedGen) return;
				if (u) {
					applyImageToNode(node.ip, u, true, resolved.id, capturedGen, pri);
				} else if (!customMeta[resolved.id]) {
					// Confirmed evicted/corrupt custom icon -> fall back cleanly to default catalog/AUTO
					var fb = resolveRouterMeta(node);
					if (fb && !fb.isCustom) {
						rec.curAssetId = fb.id;
						if (manifest && manifest.devices && manifest.devices.length > 0) {
							fetchCatalogAsset(fb.assetUrl, fb.id).then(function(fu) {
								if (fu && !destroyed && rec.gen === capturedGen) {
									applyImageToNode(node.ip, fu, !!fb.isOverride, fb.id, capturedGen, fb.isOverride ? 4 : 1);
								}
							});
							if (fb.needsAutoFetch && !fb.isOverride) maybeAutoDiscover(node, fb, rec, false);
						}
						if (selectedIp === node.ip) syncOpenInspectorLive();
					}
				}
			});
		} else if (manifest && manifest.devices && manifest.devices.length > 0) {
			fetchCatalogAsset(resolved.assetUrl, resolved.id).then(function(u) {
				if (u && !destroyed) applyImageToNode(node.ip, u, !!resolved.isOverride, resolved.id, capturedGen, pri);
			});
			if (resolved.needsAutoFetch && !resolved.isOverride) maybeAutoDiscover(node, resolved, rec, false);
		}
	}

	function update(st, fleetVitals, forceRebuild) {
		lastState = st;
		lastVitals = fleetVitals;
		if (!active || destroyed) return;

		var topo = normalizeTopology(st, fleetVitals);
		currentEdges = topo.edges;
		lastNodesByIp = Object.create(null);
		var resolvedByIp = Object.create(null);
		var activeGraceKeys = Object.create(null);
		for (var ni0 = 0; ni0 < topo.nodes.length; ni0++) {
			var tn0 = topo.nodes[ni0];
			lastNodesByIp[tn0.ip] = tn0;
			resolvedByIp[tn0.ip] = resolveRouterMeta(tn0);
			if (resolvedByIp[tn0.ip].needsAutoFetch && !resolvedByIp[tn0.ip].isOverride && !tn0.hasVitals) {
				activeGraceKeys[getOverrideKeyForNode(tn0) || String(tn0.ip)] = true;
			}
		}
		var gkList = Object.keys(graceTimers);
		for (var gki = 0; gki < gkList.length; gki++) {
			if (!activeGraceKeys[gkList[gki]]) clearGraceTimer(gkList[gki]);
		}
		var fkList = Object.keys(firstSeenFallbackAt);
		for (var fki = 0; fki < fkList.length; fki++) {
			if (!activeGraceKeys[fkList[fki]] && !graceTimers[fkList[fki]]) delete firstSeenFallbackAt[fkList[fki]];
		}
		updateHudChips(st, topo.nodes);

		var sig = topo.nodes.map(function(n) {
			var r0 = resolvedByIp[n.ip] || {};
			return [n.ip, n.mac || '', n.parentIp, n.depth, n.roleText || '', n.isPrimary ? 1 : 0, n.model, n.boardName || '', n.name || '', r0.id || '', r0.matchedBy || '', n.isActive ? 1 : 0, n.isSearching ? 1 : 0, n.donorSlotId, n.relayAp ? 1 : 0].join(':');
		}).join('|') + '|' + (manifest && manifest.devices ? manifest.devices.length : 0);

		var edgeSig = topo.edges.map(function(e) {
			return [e.from, e.to, e.signal, e.tq, e.donorSlotId, e.isActive ? 1 : 0].join(':');
		}).join('|');

		if (!forceRebuild && sig === lastTopoSig) {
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
					var clsList = ur.baseCls.slice();
					if (tCls) clsList.push(tCls);
					if (selectedIp === un.ip) clsList.push('is-selected');
					ur.el.className = clsList.join(' ');
				}
				if (manifest && manifest.devices && manifest.devices.length > 0) {
					var rm = resolveRouterMeta(un);
					if (rm && rm.needsAutoFetch && !rm.isOverride) maybeAutoDiscover(un, rm, ur, false);
				}
			}
			if (edgeSig !== lastEdgeSig) {
				lastEdgeSig = edgeSig;
				recomputeEdgesAndSize();
			}
			if (selectedIp) syncOpenInspectorLive();
			ensureLoop();
			return;
		}

		lastTopoSig = sig;
		lastEdgeSig = edgeSig;
		clearEl(floorsEl);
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
				var resolved = resolvedByIp[nd.ip] || resolveRouterMeta(nd);
				var built = buildNodeElement(nd, resolved);
				domNodes[nd.ip] = built;
				rowEl.appendChild(built.el);
				pendingLoads.push({ node: nd, resolved: resolved, rec: built });
			}
			floorsEl.appendChild(E('div', { class: 'dd-m3d-floor depth-' + Math.min(2, fi) }, [
				E('div', { class: 'dd-m3d-slab' }),
				E('div', { class: 'dd-m3d-floor-label' }, [floorLabel]),
				rowEl
			]));
		}
		for (var pl = 0; pl < pendingLoads.length; pl++) {
			startImageLoad(pendingLoads[pl].node, pendingLoads[pl].resolved, pendingLoads[pl].rec);
		}
		if (selectedIp) syncOpenInspectorLive();

		maxRowNodes = maxRow;
		var availW = (scrollerEl && scrollerEl.clientWidth) ? (scrollerEl.clientWidth - 28) : 680;
		sceneNatW = Math.max(680, maxRow * 218 + 40, availW);
		sceneEl.style.minWidth = sceneNatW + 'px';
		sceneEl.style.width = sceneNatW + 'px';
		if (typeof requestAnimationFrame === 'function') {
			if (layoutRafId && typeof cancelAnimationFrame === 'function') cancelAnimationFrame(layoutRafId);
			layoutRafId = requestAnimationFrame(function() {
				layoutRafId = 0;
				if (!active || destroyed) return;
				if (autoFitZoom) fitZoom();
				else recomputeEdgesAndSize();
				ensureLoop();
			});
		} else {
			if (autoFitZoom) fitZoom();
			else recomputeEdgesAndSize();
		}
	}

	function onVisChange() {
		if (canAnimate()) {
			if (autoFitZoom) fitZoom();
			else recomputeEdgesAndSize();
			ensureLoop();
		} else {
			stopLoop();
		}
	}

	function notifyResize() {
		if (!active || destroyed) return;
		var maxR = 1;
		if (lastState) {
			var tp = normalizeTopology(lastState, lastVitals);
			for (var i = 0; i < tp.floors.length; i++) {
				if (tp.floors[i].length > maxR) maxR = tp.floors[i].length;
			}
		}
		maxRowNodes = maxR;
		if (autoFitZoom) {
			fitZoom();
		} else {
			var aw = (scrollerEl && scrollerEl.clientWidth) ? (scrollerEl.clientWidth - 28) : 680;
			sceneNatW = Math.max(680, maxR * 218 + 40, aw);
			sceneEl.style.minWidth = sceneNatW + 'px';
			sceneEl.style.width = sceneNatW + 'px';
			applyZoomInternal(zoomScale);
		}
	}

	function onWindowResize() {
		notifyResize();
	}

	if (typeof document !== 'undefined' && document.addEventListener) {
		document.addEventListener('visibilitychange', onVisChange);
		document.addEventListener('fullscreenchange', onFsChange);
		document.addEventListener('keydown', onKeyDown);
	}
	if (typeof window !== 'undefined' && window.addEventListener) {
		window.addEventListener('resize', onWindowResize);
	}
	if (typeof ResizeObserver !== 'undefined') {
		try {
			resizeObserver = new ResizeObserver(function() {
				if (!active || destroyed) return;
				var cw = scrollerEl ? Number(scrollerEl.clientWidth || 0) : 0;
				var ch = sceneEl ? Number(sceneEl.offsetHeight || 0) : 0;
				if (Math.abs(cw - lastObsW) >= 2 || Math.abs(ch - lastObsH) >= 2) {
					lastObsW = cw;
					lastObsH = ch;
					if (autoFitZoom) fitZoom();
					else recomputeEdgesAndSize();
				}
			});
			resizeObserver.observe(sceneEl);
			resizeObserver.observe(scrollerEl);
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
			closeInspector();
			stopLoop();
		}
	}

	function destroy() {
		destroyed = true;
		active = false;
		clearAllGraceTimers();
		closeInspector();
		stopLoop();
		loadQueue.length = 0;
		if (typeof document !== 'undefined' && document.removeEventListener) {
			document.removeEventListener('visibilitychange', onVisChange);
			document.removeEventListener('fullscreenchange', onFsChange);
			document.removeEventListener('keydown', onKeyDown);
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
		openInspector: openInspector,
		closeInspector: closeInspector,
		applyZoom: applyZoom,
		fitZoom: function() { autoFitZoom = true; syncAutoFitBtnUi(); fitZoom(); },
		isAutoFit: function() { return autoFitZoom; },
		getZoomScale: function() { return zoomScale; },
		notifyResize: notifyResize,
		toggleFullscreen: toggleFullscreen,
		syncOuterFullscreenUi: syncOuterFullscreenUi,
		hasOpenEscapeTarget: function() { return !!(isFsFallback || selectedIp); },
		getEdgeGeoms: function() { return edgeGeoms.slice(); },
		getOverrideKeyForNode: getOverrideKeyForNode,
		isAnimating: function() { return rafId !== 0; }
	};
}

return baseclass.extend({
	normalizeTopology: normalizeTopology,
	parseSignalMetrics: parseSignalMetrics,
	getLinkColor: getLinkColor,
	getOverrideKeyForNode: getOverrideKeyForNode,
	createController: createController
});
// [/VERIFIED-GOLDEN]
