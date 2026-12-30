// DOANDUY Minimalist Centered Multi-Tier Router Mesh Tree & Wi-Fi Sync (v2.7.0)
'use strict';
'require baseclass';
'require rpc';
'require ui';
'require doanduy.mesh_3d as mesh3d';
'require doanduy.mesh_router_matcher as matcher';

function isValidIpv4(ip) {
    return !!(matcher && typeof matcher.isValidIpv4 === 'function' && matcher.isValidIpv4(ip));
}

var callMeshStatus  = rpc.declare({ object: 'doanduy.mesh', method: 'status', params: ['op_id'], expect: { } });
var callMeshSetMode = rpc.declare({ object: 'doanduy.mesh', method: 'setMode', params: ['mode', 'node_ip'], expect: { } });
var callMeshSetWifi = rpc.declare({ object: 'doanduy.mesh', method: 'setWifi', params: ['sync_mode', 'ssid_2g', 'ssid_5g', 'key', 'encryption', 'keep_key', 'enc_2g', 'enc_5g', 'key_2g', 'key_5g', 'keep_key_2g', 'keep_key_5g'], expect: { } });
var callMeshGetDetails = rpc.declare({ object: 'doanduy.mesh', method: 'getDetails', expect: { } });
var callMeshGetVitals  = rpc.declare({ object: 'doanduy.mesh', method: 'getVitals', expect: { } });
var callMeshNodeAction = rpc.declare({ object: 'doanduy.mesh', method: 'nodeAction', params: ['ip', 'action'], expect: { } });
var callMeshSetConfig  = rpc.declare({ object: 'doanduy.mesh', method: 'setConfig', params: ['relay_ap', 'prefer_relay', 'mesh_ssid', 'mesh_key', 'keep_mesh_key', 'force_rotate', 'topology', 'donor_uplink'], expect: { } });
var callMeshGetIcons     = rpc.declare({ object: 'doanduy.mesh', method: 'getRouterIcons', params: ['slug'], expect: { } });
var callMeshDiscoverIcon = rpc.declare({ object: 'doanduy.mesh', method: 'discoverRouterIcon', params: ['model', 'force'], expect: { } });
var callMeshSaveIcon     = rpc.declare({ object: 'doanduy.mesh', method: 'saveRouterIcon', params: ['slug', 'model', 'dataUrl', 'negative'], expect: { } });
var callMeshDeleteIcon   = rpc.declare({ object: 'doanduy.mesh', method: 'deleteRouterIcon', params: ['slug'], expect: { } });
var callMeshSetIconOverride = rpc.declare({ object: 'doanduy.mesh', method: 'setRouterIconOverride', params: ['key', 'target_type', 'target_id'], expect: { } });

function ensureTreeStyles() {
    if (document.getElementById('dd-mesh-tree-css')) return;
    var st = document.createElement('style');
    st.id = 'dd-mesh-tree-css';
    st.textContent = [
        '@keyframes ddWaveArc {',
        '  0%   { opacity: 0.18; transform: scale(0.88); }',
        '  50%  { opacity: 1.00; transform: scale(1.05); }',
        '  100% { opacity: 0.18; transform: scale(0.88); }',
        '}',
        '@keyframes ddRadar {',
        '  0%   { transform: translate(-50%, -50%) scale(0.5); opacity: 0.7; }',
        '  100% { transform: translate(-50%, -50%) scale(1.75); opacity: 0; }',
        '}',
        '.dd-arc-1 { animation: ddWaveArc 1.4s infinite ease-in-out 0.0s; transform-origin: center bottom; }',
        '.dd-arc-2 { animation: ddWaveArc 1.4s infinite ease-in-out 0.25s; transform-origin: center bottom; }',
        '.dd-arc-3 { animation: ddWaveArc 1.4s infinite ease-in-out 0.5s; transform-origin: center bottom; }',
        '.dd-radar-1 {',
        '  position: absolute; left: 50%; top: 48%; width: 120px; height: 120px; border-radius: 50%;',
        '  border: 2px solid #3b82f6; pointer-events: none; animation: ddRadar 2.1s infinite ease-out;',
        '}',
        '.dd-radar-2 {',
        '  position: absolute; left: 50%; top: 48%; width: 120px; height: 120px; border-radius: 50%;',
        '  border: 2px solid #06b6d4; pointer-events: none; animation: ddRadar 2.1s infinite ease-out 1.05s;',
        '}',
        // CSS Sơ đồ cây phân tầng tự động (Chính ở giữa trên -> Các Phụ cùng cấp nằm ngang chung 1 tầng -> Phụ mesh Phụ nằm ở tầng dưới)
        '.dd-tree-stage { display: flex; justify-content: flex-start; align-items: flex-start; padding: 18px 10px 18px; overflow: auto; position: relative; }',
        '.dd-tree-zoomwrap { position: relative; margin: auto; flex: 0 0 auto; }',
        '.dd-tree { display: block; width: max-content; min-width: max-content; transform-origin: top left; }',
        '.dd-mesh-2d-zoom { display: inline-flex; align-items: center; gap: 3px; padding: 2px 4px; border-radius: 999px; background: #f1f5f9; border: 1px solid #cbd5e1; }',
        '.dd-mesh-2d-zbtn { border: 1px solid transparent; background: transparent; color: #334155; font-size: 11px; font-weight: 800; padding: 3px 8px; border-radius: 999px; cursor: pointer; white-space: nowrap; }',
        '.dd-mesh-2d-zbtn:hover { background: #e2e8f0; }',
        '.dd-mesh-2d-zbtn.is-active { background: #2563eb; color: #ffffff; }',
        '.dd-tree ul { padding-top: 26px; position: relative; display: flex; justify-content: center; margin: 0; padding-left: 0; list-style: none; }',
        '.dd-tree li { display: flex; flex-direction: column; align-items: center; text-align: center; list-style-type: none; position: relative; padding: 26px 18px 0 18px; }',
        '.dd-tree > ul { padding-top: 0; }',
        '.dd-tree > ul > li { padding-top: 0; }',
        '.dd-tree li::before, .dd-tree li::after {',
        '  content: ""; position: absolute; top: 0; right: 50%; border-top: 2.5px solid #38bdf8; width: 50%; height: 26px;',
        '}',
        '.dd-tree li::after { right: auto; left: 50%; border-left: 2.5px solid #38bdf8; }',
        '.dd-tree li:only-child::after, .dd-tree li:only-child::before { display: none; }',
        '.dd-tree li:only-child { padding-top: 22px; }',
        '.dd-tree > ul > li:only-child { padding-top: 0; }',
        '.dd-tree li:first-child::before, .dd-tree li:last-child::after { border: 0 none; }',
        '.dd-tree li:last-child::before { border-right: 2.5px solid #38bdf8; border-radius: 0 8px 0 0; }',
        '.dd-tree li:first-child::after { border-radius: 8px 0 0 0; }',
        '.dd-tree ul ul::before {',
        '  content: ""; position: absolute; top: 0; left: 50%; border-left: 2.5px solid #38bdf8; width: 0; height: 26px; transform: translateX(-50%);',
        '}',
        '.dd-tree li:only-child::before {',
        '  display: block; content: ""; position: absolute; top: 0; left: 50%; right: auto; width: 0; height: 22px; border-top: 0; border-left: 2.5px solid #38bdf8; transform: translateX(-50%);',
        '}',
        '.dd-tree > ul > li:only-child::before { display: none; }',
        '.dd-router-node {',
        '  display: flex; flex-direction: column; align-items: center; background: #ffffff; border-radius: 16px;',
        '  padding: 14px 22px 14px; min-width: 196px; border: 2px solid #cbd5e1;',
        '  box-shadow: 0 8px 22px rgba(15, 23, 42, 0.06); position: relative; transition: transform 0.18s ease;',
        '}',
        '.dd-router-node:hover { transform: translateY(-2px); }',
        '.dd-router-node.is-main { border-color: #2563eb; }',
        '.dd-router-node.is-sub  { border-color: #0891b2; }',
        'body.dd-mesh-fs-lock { overflow: hidden !important; }',
        'body.dd-mesh-fs-lock .main-left, body.dd-mesh-fs-lock #mainmenu, body.dd-mesh-fs-lock > header, body.dd-mesh-fs-lock .slide-menu { visibility: hidden !important; pointer-events: none !important; }',
        'body.dd-mesh-fs-lock #modal_overlay, body.dd-mesh-fs-lock .modal { z-index: 100100 !important; }',
        '.dd-mesh-pane-shell {',
        '  border: 1px solid #cbd5e1; border-radius: 16px; padding: 16px 20px;',
        '  background: linear-gradient(180deg, #f8fafc 0%, #ffffff 100%); min-height: 300px; box-sizing: border-box;',
        '}',
        '.dd-mesh-pane-shell.is-fullscreen {',
        '  position: fixed; inset: 0; z-index: 99980; width: 100vw; height: 100vh; height: 100dvh;',
        '  max-width: none; margin: 0; border: 0; border-radius: 0;',
        '  display: flex; flex-direction: column; overflow-y: auto; overflow-x: hidden;',
        '  padding: clamp(10px, 1.8vw, 20px) clamp(12px, 2.4vw, 30px) 28px;',
        '  background: linear-gradient(180deg, #f1f5f9 0%, #ffffff 42%, #f8fafc 100%);',
        '}',
        '.dd-mesh-workspace { width: 100%; max-width: 1720px; margin: 0 auto; display: flex; flex-direction: column; flex: 1 1 auto; }',
        '.dd-mesh-topbar {',
        '  display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap;',
        '  gap: 8px; padding-bottom: 10px; border-bottom: 1px solid #e2e8f0;',
        '}',
        '.dd-mesh-tb-left, .dd-mesh-tb-right {',
        '  display: flex; align-items: center; flex-wrap: wrap; gap: 6px; min-width: 0;',
        '}',
        '.dd-mesh-tb-right { justify-content: flex-end; margin-left: auto; }',
        '.dd-mesh-dev-chip {',
        '  display: inline-flex; align-items: center; gap: 4px;',
        '  padding: 4px 10px; border-radius: 999px;',
        '  background: #0f172a; color: #f8fafc; border: 1px solid #334155;',
        '  font-size: 11.5px; font-weight: 800; white-space: nowrap;',
        '  max-width: 320px; overflow: hidden; text-overflow: ellipsis;',
        '}',
        '.dd-mesh-dev-chip.is-master { background: #1e3a8a; border-color: #2563eb; }',
        '.dd-mesh-dev-ip { color: #38bdf8; font-family: Consolas, "Cascadia Mono", monospace; font-weight: 700; }',
        '.dd-mesh-dev-chip.is-master .dd-mesh-dev-ip { color: #bae6fd; }',
        'select.dd-mesh-role-select {',
        '  width: auto !important; min-width: 0 !important; max-width: 100%;',
        '  height: auto !important; line-height: 1.25 !important;',
        '  padding: 5px 10px !important; margin: 0 !important;',
        '  border: 1px solid #cbd5e1 !important; border-radius: 999px !important;',
        '  font-size: 11.5px !important; font-weight: 700 !important;',
        '  background: #ffffff !important; color: #0f172a !important;',
        '  appearance: auto !important; -webkit-appearance: menulist !important;',
        '  cursor: pointer;',
        '}',
        'a.dd-mesh-go-master {',
        '  display: none; align-items: center; gap: 4px;',
        '  padding: 5px 11px; border-radius: 999px;',
        '  background: #eff6ff; color: #1d4ed8 !important; border: 1px solid #93c5fd;',
        '  font-size: 11.5px; font-weight: 800; white-space: nowrap; text-decoration: none !important;',
        '}',
        'a.dd-mesh-go-master:hover { background: #dbeafe; border-color: #60a5fa; }',
        '.dd-mesh-pane-shell.is-fullscreen .dd-mesh-topbar {',
        '  position: sticky; top: 0; z-index: 30; margin: 0 0 12px; padding: 10px 14px;',
        '  border: 1px solid #cbd5e1; border-radius: 14px;',
        '  background: rgba(255, 255, 255, 0.94); backdrop-filter: blur(10px);',
        '  box-shadow: 0 6px 20px rgba(15, 23, 42, 0.08);',
        '}',
        '.dd-mesh-pane-shell.is-fullscreen .dd-tree-stage {',
        '  flex: 1 1 auto; min-height: clamp(240px, 48vh, 640px); align-items: flex-start; width: 100%; box-sizing: border-box;',
        '}',
        '.dd-mesh-btn-fs {',
        '  display: inline-flex; align-items: center; gap: 5px; font-weight: 800; font-size: 12px;',
        '  padding: 6px 13px; border-radius: 999px; cursor: pointer; white-space: nowrap;',
        '  border: 1.5px solid #cbd5e1; background: #ffffff; color: #0f172a; transition: all 0.16s ease;',
        '}',
        '.dd-mesh-btn-fs.is-exit { border-color: #fca5a5; background: #fef2f2; color: #b91c1c; }',
        '.dd-mesh-btn-fs.is-exit:hover { background: #fee2e2; border-color: #f87171; }',
        '.dd-mesh-btn-fs.is-enter:hover { background: #eff6ff; border-color: #60a5fa; color: #1d4ed8; }',
        '@media (max-width: 768px) {',
        '  .dd-mesh-pane-shell.is-fullscreen { padding: 8px 10px 22px; }',
        '  .dd-mesh-pane-shell.is-fullscreen .dd-mesh-topbar { padding: 8px 10px; gap: 8px; }',
        '  .dd-tree li { padding: 20px 8px 0 8px; }',
        '  .dd-router-node { min-width: 164px; padding: 12px 14px; }',
        '  .dd-mesh-btn-fs { padding: 5px 10px; font-size: 11.5px; }',
        '}'
    ].join('\n');
    document.head.appendChild(st);
}

function formatMMSS(sec) {
    var s = Math.max(0, parseInt(sec || 0, 10));
    var m = Math.floor(s / 60);
    var r = s % 60;
    return (m < 10 ? '0' + m : '' + m) + ':' + (r < 10 ? '0' + r : '' + r);
}

// Hình ảnh chiếc Router giống nhau sắc nét cho cả Router Chính & Router Phụ + sóng Wi-Fi trên ăng-ten
function createRouterSvg(isPrimary, isSearching, isActive, uid) {
    var wrap = E('div', {
        style: 'position: relative; width: 164px; height: 126px; display: flex; align-items: center; justify-content: center;'
    });

    if (isSearching) {
        wrap.appendChild(E('div', { class: 'dd-radar-1' }));
        wrap.appendChild(E('div', { class: 'dd-radar-2' }));
    }

    var gradStart = isPrimary ? '#1e3a8a' : '#0f766e';
    var gradEnd   = isPrimary ? '#2563eb' : '#06b6d4';
    var waveCol   = isSearching ? '#2563eb' : (isActive ? '#10b981' : '#94a3b8');
    var ledCol    = isActive ? '#22c55e' : '#94a3b8';
    var gid       = 'ddRGrad_' + uid;

    var wavePaths = '';
    if (isSearching || isActive) {
        var c1 = isSearching ? ' class="dd-arc-1"' : '';
        var c2 = isSearching ? ' class="dd-arc-2"' : '';
        var c3 = isSearching ? ' class="dd-arc-3"' : '';
        wavePaths =
            '<g fill="none" stroke="' + waveCol + '" stroke-linecap="round">' +
                '<path' + c1 + ' d="M71 29 Q82 20 93 29" stroke-width="2.8"/>' +
                '<path' + c2 + ' d="M63 21 Q82 8 101 21" stroke-width="2.6"/>' +
                '<path' + c3 + ' d="M55 13 Q82 -3 109 13" stroke-width="2.4"/>' +
                '<circle cx="82" cy="34" r="3" fill="' + waveCol + '" stroke="none"/>' +
            '</g>';
    }

    var safeGid = String(gid || '').replace(/[^A-Za-z0-9_-]/g, '');
    wrap.innerHTML +=
        '<svg width="164" height="122" viewBox="0 0 164 122" xmlns="http://www.w3.org/2000/svg" style="position: relative; z-index: 2;">' +
            '<defs>' +
                '<linearGradient id="' + safeGid + '" x1="0%" y1="0%" x2="100%" y2="100%">' +
                    '<stop offset="0%" stop-color="' + gradStart + '"/>' +
                    '<stop offset="100%" stop-color="' + gradEnd + '"/>' +
                '</linearGradient>' +
            '</defs>' +
            wavePaths +
            '<rect x="34" y="28" width="5" height="46" rx="2.5" transform="rotate(-12 36 70)" fill="#1e293b"/>' +
            '<rect x="58" y="22" width="5" height="50" rx="2.5" transform="rotate(-4 60 70)" fill="#1e293b"/>' +
            '<rect x="101" y="22" width="5" height="50" rx="2.5" transform="rotate(4 103 70)" fill="#1e293b"/>' +
            '<rect x="125" y="28" width="5" height="46" rx="2.5" transform="rotate(12 127 70)" fill="#1e293b"/>' +
            '<ellipse cx="82" cy="112" rx="58" ry="6" fill="rgba(15,23,42,0.12)"/>' +
            '<polygon points="30,68 134,68 144,82 20,82" fill="url(#' + safeGid + ')"/>' +
            '<rect x="20" y="80" width="124" height="24" rx="7" fill="#0f172a"/>' +
            '<rect x="24" y="83" width="116" height="18" rx="5" fill="#1e293b"/>' +
            '<circle cx="38" cy="92" r="3.2" fill="' + ledCol + '"/>' +
            '<circle cx="50" cy="92" r="3.2" fill="' + ledCol + '"/>' +
            '<circle cx="62" cy="92" r="3.2" fill="' + (isSearching ? '#38bdf8' : ledCol) + '"/>' +
            '<circle cx="74" cy="92" r="3.2" fill="' + (isSearching ? '#60a5fa' : '#38bdf8') + '"/>' +
            '<rect x="100" y="88" width="28" height="2.5" rx="1.2" fill="#475569"/>' +
            '<rect x="100" y="93" width="28" height="2.5" rx="1.2" fill="#475569"/>' +
            '<rect x="30" y="104" width="12" height="5" rx="2" fill="#334155"/>' +
            '<rect x="122" y="104" width="12" height="5" rx="2" fill="#334155"/>' +
        '</svg>';

    return wrap;
}

function createVisualNodeBox(opts) {
    var isPrimary = !!opts.isPrimary;
    var badgeGrad = isPrimary
        ? 'linear-gradient(135deg, #1d4ed8, #2563eb)'
        : 'linear-gradient(135deg, #0e7490, #06b6d4)';

    var realIp = isValidIpv4(opts.ip) ? String(opts.ip).trim() : '';
    var safeUrl = (realIp && opts.clickableUrl && /^https?:\/\/[0-9.]+$/.test(opts.clickableUrl)) ? opts.clickableUrl : '';
    var ipEl = safeUrl
        ? E('a', {
            href: safeUrl,
            target: '_blank',
            rel: 'noopener noreferrer',
            style: 'font-size: 13px; font-weight: 800; font-family: monospace; color: #0284c7; text-decoration: none; margin-top: 2px;'
        }, [realIp + ' ↗'])
        : E('div', {
            style: 'font-size: 13px; font-weight: 800; font-family: monospace; color: #475569; margin-top: 2px;'
        }, [realIp || '—']);

    var card = E('div', {
        class: 'dd-router-node ' + (isPrimary ? 'is-main' : 'is-sub')
    }, [
        opts.signal ? E('div', {
            style: 'display: inline-flex; align-items: center; gap: 4px; padding: 2px 9px; border-radius: 999px; background: ' + (/Dây/i.test(opts.signal) ? '#eff6ff; border: 1px solid #93c5fd; color: #1d4ed8;' : '#ecfdf5; border: 1px solid #6ee7b7; color: #047857;') + ' font-size: 11px; font-weight: 800; margin-bottom: -4px;'
        }, [(/Dây/i.test(opts.signal) ? '🔌 ' : '📶 ') + opts.signal + (opts.tq > 0 ? (' · TQ ' + opts.tq + '/255') : '')]) : E('span'),

        createRouterSvg(isPrimary, !!opts.isSearching, opts.isActive !== false, opts.uid || Math.floor(Math.random() * 99999)),

        E('div', {
            style: 'margin-top: -2px; padding: 5px 18px; border-radius: 999px; font-size: 12.5px; font-weight: 900; letter-spacing: 0.5px; color: #ffffff; background: ' + badgeGrad + '; box-shadow: 0 2px 8px rgba(15,23,42,0.18);'
        }, [opts.roleText || (isPrimary ? 'ROUTER CHÍNH' : 'ROUTER PHỤ')]),

        (opts.tierDepth >= 2 || opts.relayAp || opts.donorSlotId > 0) ? E('div', {
            style: 'display: flex; flex-wrap: wrap; justify-content: center; gap: 4px; margin-top: 6px;'
        }, [
            opts.tierDepth >= 2 ? E('span', { style: 'padding: 1px 7px; border-radius: 999px; font-size: 10.5px; font-weight: 800; background: #ede9fe; color: #6d28d9; border: 1px solid #c4b5fd;' }, ['📶 Tầng ' + opts.tierDepth]) : E('span'),
            opts.relayAp ? E('span', { style: 'padding: 1px 7px; border-radius: 999px; font-size: 10.5px; font-weight: 800; background: #e0f2fe; color: #0369a1; border: 1px solid #7dd3fc;' }, ['📡 Relay Tầng ' + (opts.tierDepth || 1)]) : E('span'),
            opts.donorSlotId > 0 ? E('span', { style: 'padding: 1px 7px; border-radius: 999px; font-size: 10.5px; font-weight: 800; background: #dcfce7; color: #15803d; border: 1px solid #86efac;' }, ['🚀 Góp 5G #' + opts.donorSlotId]) : E('span')
        ]) : E('span'),

        E('div', {
            style: 'font-size: 14px; font-weight: 800; color: #0f172a; margin-top: 8px;'
        }, [opts.model || (isPrimary ? 'Router Chính' : 'Router Phụ')]),

        ipEl,

        opts.vitals ? (function(v) {
            var vParts = [];
            if (typeof v.cpu_pct === 'number') vParts.push('CPU ' + v.cpu_pct + '%');
            if (Number(v.temp_c || 0) > 0) vParts.push(v.temp_c + '°C');
            if (Number(v.mem_avail_mb || 0) > 0) vParts.push(v.mem_avail_mb + 'MB');
            if (v.offload) vParts.push(String(v.offload));
            return vParts.length > 0 ? E('div', {
                style: 'font-size: 10.5px; font-weight: 700; color: ' + (v.thermal_state === 'hot' ? '#b91c1c' : (v.thermal_state === 'warm' ? '#b45309' : '#475569')) + '; background: ' + (v.thermal_state === 'hot' ? '#fef2f2' : (v.thermal_state === 'warm' ? '#fffbeb' : '#f1f5f9')) + '; border-radius: 6px; padding: 2px 8px; margin-top: 5px;'
            }, [vParts.join(' · ')]) : E('span');
        })(opts.vitals) : E('span'),

        (opts.onNodeAction && realIp) ? E('div', {
            style: 'display: flex; gap: 5px; margin-top: 6px;'
        }, [
            E('button', {
                type: 'button', class: 'btn',
                title: 'Nháy đèn LED 15 giây để nhận diện vị trí router trong nhà',
                style: 'padding: 2px 7px; font-size: 10.5px; border-radius: 6px;',
                click: function() { opts.onNodeAction(realIp, 'locate_led'); }
            }, ['💡 Đèn']),
            !isPrimary ? E('button', {
                type: 'button', class: 'btn',
                title: 'Khởi động lại riêng Node phụ này',
                style: 'padding: 2px 7px; font-size: 10.5px; border-radius: 6px; color: #b91c1c;',
                click: function() {
                    if (confirm('Khởi động lại Node phụ ' + realIp + '?')) opts.onNodeAction(realIp, 'reboot');
                }
            }, ['🔄 Reboot']) : E('span')
        ]) : E('span')
    ]);

    if (opts.isCurrent) {
        card.appendChild(E('span', {
            title: 'Thiết bị đang mở trình duyệt',
            style: 'position: absolute; top: 10px; right: 10px; width: 10px; height: 10px; border-radius: 50%; background: #22c55e; box-shadow: 0 0 0 3px #dcfce7;'
        }));
    }

    return card;
}

// Dựng đệ quy các tầng cây Mesh:
// - Cùng gắn vào Router Chính -> Nằm ngang chung Tầng 1
// - Phụ gắn vào Phụ -> Tự động nằm ở Tầng dưới ngay dưới cục Phụ đó
function buildSubtreeLi(nodeData, childrenMap, currentIp, idxSeed, seenSet, depth) {
    var ip = nodeData.ip || '';
    var realIp = isValidIpv4(ip) ? String(ip).trim() : '';
    var seen = seenSet || {};
    var curDepth = depth || 0;
    if (ip) seen[ip] = true;
    var li = E('li', {}, [
        createVisualNodeBox({
            isPrimary: !!nodeData.isPrimary,
            isSearching: !!nodeData.isSearching,
            isActive: nodeData.isActive !== false,
            isCurrent: ip === currentIp,
            roleText: nodeData.roleText,
            model: nodeData.model,
            ip: realIp,
            signal: nodeData.signal || '',
            tq: Number(nodeData.tq || 0),
            tierDepth: Number(nodeData.tierDepth || 0),
            donorSlotId: Number(nodeData.donorSlotId || 0),
            relayAp: !!nodeData.relayAp || ((childrenMap[ip] || []).length > 0 && !nodeData.isPrimary),
            clickableUrl: (realIp && ip !== currentIp) ? ('http://' + realIp) : '',
            vitals: nodeData.vitals || null,
            onNodeAction: nodeData.onNodeAction || null,
            uid: idxSeed + '_' + String(ip || 'node').replace(/[^A-Za-z0-9_]/g, '_')
        })
    ]);

    var kids = (curDepth < 8) ? (childrenMap[ip] || []).filter(function(c) { return !c.ip || !seen[c.ip]; }) : [];
    if (kids.length > 0) {
        var ul = E('ul', {});
        kids.forEach(function(child, cIdx) {
            ul.appendChild(buildSubtreeLi(child, childrenMap, currentIp, idxSeed + '_' + cIdx, Object.assign({}, seen), curDepth + 1));
        });
        li.appendChild(ul);
    }
    return li;
}

return baseclass.extend({
    renderPane: function() {
        ensureTreeStyles();

        var latestState = null;
        var fleetVitals = {};
        var lastVitalsTs = 0;
        var vitalsEpoch = 0;
        var lastAppliedVitalsEpoch = 0;
        var lastPeerMacByIp = Object.create(null);
        var ipReplaceEpoch = Object.create(null);
        var formDirty = false;
        var uiSyncMode = null;
        var wifiHold = null;

        var statusPill = E('span', {
            style: 'font-size: 12px; font-weight: 800; padding: 4px 12px; border-radius: 999px; background: #f1f5f9; color: #334155;'
        }, '⏳');

        var committedMode = 'auto';
        var latestIsR1Tunnel = false;
        var btnOnAction = 'auto';
        var btnOn = E('button', {
            class: 'btn cbi-button cbi-button-apply',
            style: 'font-weight: 800; padding: 5px 13px; border-radius: 999px; font-size: 11.5px; color: #ffffff; white-space: nowrap;',
            click: function() {
                toggleMesh(btnOnAction || 'auto');
            }
        }, '🟢 Bật Auto-Mesh');

        var btnGoMaster = E('a', {
            class: 'dd-mesh-go-master',
            href: '#',
            target: '_blank',
            rel: 'noopener noreferrer'
        }, ['↗ Router Chính']);

        var devModelSpan = E('span', {}, ['Router']);
        var devSepSpan = E('span', { style: 'display: none; opacity: 0.65;' }, ['·']);
        var devIpSpan = E('span', { class: 'dd-mesh-dev-ip', style: 'display: none;' }, ['']);
        var devChip = E('span', {
            class: 'dd-mesh-dev-chip',
            title: 'Thiết bị đang mở trình duyệt'
        }, [devModelSpan, devSepSpan, devIpSpan]);

        var roleDirty = false;
        var pendingOpId = null;
        var modeOpInFlight = false;

        var selRoleMode = E('select', {
            class: 'dd-mesh-role-select',
            title: 'Chọn chế độ Mesh (Mặc định: Tự động Mesh)',
            change: function() { syncRoleApplyUi(); }
        }, [
            E('option', { value: 'auto' }, '🔄 Tự động Mesh'),
            E('option', { value: 'controller' }, '👑 Ép Router Chính'),
            E('option', { value: 'node' }, '📡 Ép Router Phụ'),
            E('option', { value: 'off' }, '🚫 Không dùng Mesh (Độc lập)')
        ]);

        var topoPill = E('span', {
            style: 'display: none; font-size: 11px; font-weight: 800; padding: 4px 9px; border-radius: 999px; background: #ecfeff; color: #0e7490; border: 1px solid #a5f3fc; white-space: nowrap;'
        }, '');

        var btnApplyRole = E('button', {
            type: 'button',
            class: 'btn cbi-button',
            style: 'display: none; align-items: center; font-weight: 800; padding: 5px 12px; border-radius: 999px; font-size: 11.5px; border: 1px solid #1d4ed8; background: #2563eb; color: #ffffff; white-space: nowrap;',
            click: function() { toggleMesh(selRoleMode.value || 'auto'); }
        }, 'Áp dụng');

        function syncRoleApplyUi() {
            roleDirty = (selRoleMode.value !== committedMode);
            btnApplyRole.style.display = (roleDirty && !latestIsR1Tunnel) ? 'inline-flex' : 'none';
        }

        var treeStage = E('div', { class: 'dd-tree-stage', style: 'display: none;' }, '');
        var mesh3dStage = E('div', { style: 'display: block; margin-top: 12px;' });
        var viewMode = '3d';
        var mesh3dCtrl = null;
        var autoFit2d = true;
        var scale2d = 1.0;
        var ZOOM_2D_STEPS = [0.35, 0.45, 0.55, 0.65, 0.75, 0.85, 1.0, 1.15, 1.25];
        var lastStageW = 0;
        var lastWinH = 0;
        var settleRaf1 = 0;
        var settleRaf2 = 0;

        function measure2dNatural(treeEl) {
            if (!treeEl) return { w: 0, h: 0 };
            return {
                w: Number(treeEl.offsetWidth || treeEl.scrollWidth || 0),
                h: Number(treeEl.offsetHeight || treeEl.scrollHeight || 0)
            };
        }

        function computeAvailableFullscreenStageHeight() {
            var shellH = Number((typeof meshShell !== 'undefined' && meshShell && meshShell.clientHeight) || (typeof window !== 'undefined' && window.innerHeight) || 720);
            var topH = Number((typeof topbarEl !== 'undefined' && topbarEl && topbarEl.offsetHeight) || 58);
            var bannerH = 0;
            if (typeof r1TunnelBanner !== 'undefined' && r1TunnelBanner && r1TunnelBanner.style.display !== 'none') bannerH += Number(r1TunnelBanner.offsetHeight || 44);
            if (typeof opErrorBanner !== 'undefined' && opErrorBanner && opErrorBanner.style.display !== 'none') bannerH += Number(opErrorBanner.offsetHeight || 44);
            if (typeof meshNoticeBanner !== 'undefined' && meshNoticeBanner && meshNoticeBanner.style.display !== 'none') bannerH += Number(meshNoticeBanner.offsetHeight || 44);
            return Math.max(220, shellH - topH - bannerH - 110);
        }

        function cancelSettleRafs() {
            if (typeof cancelAnimationFrame === 'function') {
                if (settleRaf1) { cancelAnimationFrame(settleRaf1); settleRaf1 = 0; }
                if (settleRaf2) { cancelAnimationFrame(settleRaf2); settleRaf2 = 0; }
            } else {
                settleRaf1 = 0;
                settleRaf2 = 0;
            }
        }

        function scheduleLayoutSettle() {
            cancelSettleRafs();
            function runSettle() {
                if (meshDestroyed || pane.style.display === 'none') return;
                if (viewMode === '2d') fit2dTree(false);
                else if (mesh3dCtrl && typeof mesh3dCtrl.notifyResize === 'function') mesh3dCtrl.notifyResize();
            }
            if (typeof requestAnimationFrame === 'function') {
                settleRaf1 = requestAnimationFrame(function() {
                    settleRaf1 = 0;
                    if (meshDestroyed || pane.style.display === 'none') return;
                    runSettle();
                    settleRaf2 = requestAnimationFrame(function() {
                        settleRaf2 = 0;
                        runSettle();
                    });
                });
            } else {
                runSettle();
            }
        }

        function update2dZoomUi() {
            lbl2dZoom.textContent = Math.round(scale2d * 100) + '%';
            btn2dAuto.className = 'dd-mesh-2d-zbtn' + (autoFit2d ? ' is-active' : '');
        }

        function apply2dZoom(nextScale, isManual) {
            if (isManual) autoFit2d = false;
            scale2d = Math.max(0.35, Math.min(1.25, Number(nextScale || 1)));
            var wrapEl = (typeof treeStage.querySelector === 'function') ? treeStage.querySelector('.dd-tree-zoomwrap') : null;
            var treeEl = (typeof treeStage.querySelector === 'function') ? treeStage.querySelector('.dd-tree') : null;
            if (!wrapEl && treeStage.firstChild) wrapEl = treeStage.firstChild;
            if (!treeEl && wrapEl && wrapEl.firstChild) treeEl = wrapEl.firstChild;
            if (treeEl) {
                var nat = measure2dNatural(treeEl);
                treeEl.style.transform = (scale2d === 1) ? '' : ('scale(' + scale2d + ')');
                if (wrapEl) {
                    if (nat.w > 0) wrapEl.style.width = Math.round(nat.w * scale2d) + 'px';
                    if (nat.h > 0) wrapEl.style.height = Math.round(nat.h * scale2d) + 'px';
                }
            }
            update2dZoomUi();
        }

        function fit2dTree(forceFit) {
            if (!forceFit && (viewMode !== '2d' || pane.style.display === 'none')) return;
            var wrapEl = (typeof treeStage.querySelector === 'function') ? treeStage.querySelector('.dd-tree-zoomwrap') : null;
            var treeEl = (typeof treeStage.querySelector === 'function') ? treeStage.querySelector('.dd-tree') : null;
            if (!wrapEl && treeStage.firstChild) wrapEl = treeStage.firstChild;
            if (!treeEl && wrapEl && wrapEl.firstChild) treeEl = wrapEl.firstChild;
            if (!treeEl) return;
            var nat = measure2dNatural(treeEl);
            if (!autoFit2d) {
                apply2dZoom(scale2d, false);
                return;
            }
            var availW = Math.max(240, Number(treeStage.clientWidth || (typeof window !== 'undefined' && window.innerWidth) || 960) - 20);
            var sW = nat.w > 0 ? (availW / nat.w) : 1;
            var sH = 1.15;
            if (isMeshFullscreen) {
                var availH = computeAvailableFullscreenStageHeight();
                sH = (availH > 0 && nat.h > 0) ? (availH / nat.h) : 1.15;
            }
            var fit = Math.max(0.35, Math.min(1.15, Math.round(Math.min(sW, sH, 1.15) * 100) / 100));
            apply2dZoom(fit, false);
        }

        function scheduleFit2dTree() {
            if (typeof requestAnimationFrame === 'function') {
                requestAnimationFrame(function() { fit2dTree(false); });
            } else {
                fit2dTree(false);
            }
        }

        function step2dZoom(dir) {
            var curIdx = 6;
            var minDiff = 99;
            for (var i = 0; i < ZOOM_2D_STEPS.length; i++) {
                var d = Math.abs(ZOOM_2D_STEPS[i] - scale2d);
                if (d < minDiff) { minDiff = d; curIdx = i; }
            }
            var nextIdx = Math.max(0, Math.min(ZOOM_2D_STEPS.length - 1, curIdx + dir));
            apply2dZoom(ZOOM_2D_STEPS[nextIdx], true);
        }

        var btn2dOut = E('button', { type: 'button', class: 'dd-mesh-2d-zbtn', title: 'Thu nhỏ sơ đồ 2D', click: function() { step2dZoom(-1); } }, '−');
        var lbl2dZoom = E('span', { style: 'font-size:10.5px;font-weight:800;min-width:34px;text-align:center;color:#334155;' }, '100%');
        var btn2dIn = E('button', { type: 'button', class: 'dd-mesh-2d-zbtn', title: 'Phóng to sơ đồ 2D', click: function() { step2dZoom(1); } }, '+');
        var btn2dAuto = E('button', {
            type: 'button', class: 'dd-mesh-2d-zbtn is-active',
            title: 'Tự động co giãn sơ đồ 2D vừa khung mọi màn hình',
            click: function() { autoFit2d = true; fit2dTree(true); }
        }, 'Auto vừa khung');
        var zoom2dWrap = E('div', { class: 'dd-mesh-2d-zoom', style: 'display: none;' }, [btn2dOut, lbl2dZoom, btn2dIn, btn2dAuto]);

        function updateViewToggleUi() {
            var is3d = (viewMode === '3d');
            btnView2d.style.background = !is3d ? '#2563eb' : 'transparent';
            btnView2d.style.color      = !is3d ? '#ffffff' : '#475569';
            btnView3d.style.background = is3d ? '#0e7490' : 'transparent';
            btnView3d.style.color      = is3d ? '#ffffff' : '#475569';
            zoom2dWrap.style.display   = !is3d ? 'inline-flex' : 'none';
        }

        function ensure3dController() {
            if (meshDestroyed) return null;
            if (mesh3dCtrl) return mesh3dCtrl;
            if (!mesh3d || typeof mesh3d.createController !== 'function') return null;
            try {
                mesh3dCtrl = mesh3d.createController({
                    container: mesh3dStage,
                    onNodeAction: handleNodeAction,
                    onToggleFullscreen: function() { setMeshFullscreen(!isMeshFullscreen); },
                    isOuterFullscreen: function() { return isMeshFullscreen; },
                    isModalOpen: isLuciModalOpen,
                    getFullscreenStageHeight: computeAvailableFullscreenStageHeight,
                    rpc: {
                        getIcons: callMeshGetIcons,
                        discoverIcon: callMeshDiscoverIcon,
                        saveIcon: callMeshSaveIcon,
                        deleteIcon: callMeshDeleteIcon,
                        setIconOverride: callMeshSetIconOverride,
                        getDetails: callMeshGetDetails
                    }
                });
            } catch (e) {
                mesh3dCtrl = null;
            }
            return mesh3dCtrl;
        }

        function resetViewScroll() {
            if (typeof meshShell !== 'undefined' && meshShell) meshShell.scrollTop = 0;
            if (treeStage) { treeStage.scrollLeft = 0; treeStage.scrollTop = 0; }
        }

        function applyViewModeLayout(resetScroll) {
            updateViewToggleUi();
            if (viewMode === '3d') {
                var ctrl = ensure3dController();
                if (!ctrl) {
                    viewMode = '2d';
                    updateViewToggleUi();
                    mesh3dStage.style.display = 'none';
                    treeStage.style.display = '';
                    if (resetScroll) resetViewScroll();
                    scheduleFit2dTree();
                    return;
                }
                treeStage.style.display = 'none';
                mesh3dStage.style.display = 'block';
                var visible = (pane.style.display !== 'none') && !meshDestroyed;
                ctrl.setActive(visible);
                if (typeof ctrl.syncOuterFullscreenUi === 'function') ctrl.syncOuterFullscreenUi(isMeshFullscreen);
                if (visible && latestState) ctrl.update(latestState, fleetVitals);
                if (resetScroll) resetViewScroll();
                if (visible) scheduleLayoutSettle();
            } else {
                mesh3dStage.style.display = 'none';
                treeStage.style.display = '';
                if (mesh3dCtrl) mesh3dCtrl.setActive(false);
                if (resetScroll) resetViewScroll();
                scheduleLayoutSettle();
            }
        }

        function switchViewMode(mode) {
            var next = (mode === '3d') ? '3d' : '2d';
            var changed = (viewMode !== next);
            viewMode = next;
            applyViewModeLayout(changed);
        }

        var btnView2d = E('button', {
            type: 'button',
            title: 'Sơ đồ 2D Cây',
            style: 'border: 0; border-radius: 999px; padding: 4px 10px; font-size: 11.5px; font-weight: 800; cursor: pointer; background: transparent; color: #475569; white-space: nowrap;',
            click: function() { switchViewMode('2d'); }
        }, '🌿 2D');

        var btnView3d = E('button', {
            type: 'button',
            title: 'Sơ đồ 3D Thực Tế',
            style: 'border: 0; border-radius: 999px; padding: 4px 10px; font-size: 11.5px; font-weight: 800; cursor: pointer; background: #0e7490; color: #ffffff; white-space: nowrap;',
            click: function() { switchViewMode('3d'); }
        }, '🧊 3D');

        var viewToggleWrap = E('div', {
            style: 'display: inline-flex; align-items: center; gap: 2px; padding: 2px; border-radius: 999px; background: #e2e8f0; border: 1px solid #cbd5e1;'
        }, [btnView2d, btnView3d]);

        var r1TunnelBanner = E('div', {
            style: 'display: none; margin-top: 10px; padding: 9px 12px; border-radius: 10px; background: #eff6ff; border: 1px solid #93c5fd; color: #1e40af; font-size: 12.5px; font-weight: 700;'
        }, '🔵 Router đang bật r1_lan_tunnel (L2 Bridge 172.31.252.x) nên nút Bật/Tắt/Đổi vai trò Auto-Mesh & nút WPS tạm khóa. Hãy tắt r1_lan_tunnel nếu muốn chuyển về Auto-Mesh chuẩn, hoặc kiểm tra khóa DOANDUY_MESH nếu backhaul đang mất kết nối.');

        var opErrorBanner = E('div', {
            style: 'display: none; margin-top: 10px; padding: 9px 12px; border-radius: 10px; background: #fef2f2; border: 1px solid #fca5a5; color: #b91c1c; font-size: 12.5px; font-weight: 700;'
        }, '');

        // --- Wi-Fi Mesh Sync / Custom Override Card ---
        var wifiSummaryEl = E('div', {
            style: 'display: flex; flex-wrap: wrap; align-items: center; gap: 8px; font-size: 12.5px; color: #334155;'
        }, 'Đang tải thông tin Wi-Fi...');

        var btnModeMaster = E('button', {
            type: 'button',
            class: 'btn cbi-button',
            style: 'font-weight: 800; padding: 5px 12px; border-radius: 999px; font-size: 12px;',
            click: function() { applyMasterSync(); }
        }, '🔄 Đồng bộ Router Chính (Mặc định)');

        var btnModeCustom = E('button', {
            type: 'button',
            class: 'btn cbi-button',
            style: 'font-weight: 800; padding: 5px 12px; border-radius: 999px; font-size: 12px;',
            click: function() {
                uiSyncMode = 'custom';
                formDirty = true;
                updateWifiPanelVisibility();
            }
        }, '✏️ Tùy chỉnh Wi-Fi riêng');

        function makeEncSelect(onChange) {
            return E('select', {
                style: 'width: 100%; padding: 7px 10px; border: 1px solid #cbd5e1; border-radius: 8px; font-size: 13px; background: #fff; color: #0f172a;',
                change: onChange
            }, [
                E('option', { value: 'psk2' }, 'WPA2-PSK (Khuyên dùng)'),
                E('option', { value: 'psk-mixed' }, 'WPA/WPA2 Hỗn hợp'),
                E('option', { value: 'sae-mixed' }, 'WPA2/WPA3 Hỗn hợp'),
                E('option', { value: 'none' }, 'Không mật khẩu (Open)')
            ]);
        }

        function makeKeyField(onInput) {
            var vis = false;
            var inp = E('input', {
                type: 'password',
                maxlength: '63',
                placeholder: 'Để trống nếu giữ mật khẩu hiện tại',
                style: 'flex: 1; min-width: 0; padding: 7px 10px; border: 1px solid #cbd5e1; border-radius: 8px; font-size: 13px; background: #fff; color: #0f172a;',
                input: onInput
            });
            var btn = E('button', {
                type: 'button',
                class: 'btn cbi-button',
                style: 'padding: 6px 10px; border-radius: 8px; font-size: 12px;',
                click: function() {
                    vis = !vis;
                    inp.type = vis ? 'text' : 'password';
                    btn.textContent = vis ? '🙈' : '👁️';
                }
            }, '👁️');
            return { input: inp, btn: btn, wrap: E('div', { style: 'display: flex; gap: 6px;' }, [inp, btn]) };
        }

        var inSsid2g = E('input', {
            type: 'text',
            maxlength: '32',
            placeholder: 'Tên Wi-Fi 2.4GHz',
            style: 'width: 100%; padding: 7px 10px; border: 1px solid #cbd5e1; border-radius: 8px; font-size: 13px; background: #fff; color: #0f172a;',
            input: function() { formDirty = true; }
        });

        var inSsid5g = E('input', {
            type: 'text',
            maxlength: '32',
            placeholder: 'Tên Wi-Fi 5GHz',
            style: 'width: 100%; padding: 7px 10px; border: 1px solid #cbd5e1; border-radius: 8px; font-size: 13px; background: #fff; color: #0f172a;',
            input: function() { formDirty = true; }
        });

        var key2Field = makeKeyField(function() { formDirty = true; });
        var key5Field = makeKeyField(function() { formDirty = true; });
        var inKey2g = key2Field.input;
        var inKey5g = key5Field.input;

        var selEnc2g = makeEncSelect(function() {
            formDirty = true;
            inKey2g.disabled = (selEnc2g.value === 'none');
        });
        var selEnc5g = makeEncSelect(function() {
            formDirty = true;
            inKey5g.disabled = (selEnc5g.value === 'none');
        });

        var btnCopy2to5 = E('button', {
            type: 'button',
            class: 'btn cbi-button',
            style: 'font-size: 11.5px; font-weight: 700; padding: 4px 10px; border-radius: 8px;',
            click: function() {
                formDirty = true;
                if ((inSsid2g.value || '').trim()) inSsid5g.value = inSsid2g.value;
                selEnc5g.value = selEnc2g.value;
                inKey5g.disabled = (selEnc5g.value === 'none');
                if (inKey2g.value) inKey5g.value = inKey2g.value;
            }
        }, '📋 Chép cấu hình 2.4G → 5G');

        var wirelessUrl = (typeof L !== 'undefined' && typeof L.url === 'function') ? L.url('admin/network/wireless') : '/cgi-bin/luci/admin/network/wireless';
        var btnOpenWireless = E('a', {
            href: wirelessUrl,
            class: 'btn cbi-button',
            style: 'font-weight: 700; padding: 5px 12px; border-radius: 999px; font-size: 12px; background: #fff; color: #334155; border: 1px solid #cbd5e1; text-decoration: none;'
        }, '⚙️ Mạng → Không dây');

        var btnSaveWifi = E('button', {
            type: 'button',
            class: 'btn cbi-button cbi-button-apply',
            style: 'font-weight: 800; padding: 7px 18px; border-radius: 10px; font-size: 13px;',
            click: function() { saveCustomWifi(); }
        }, '💾 Lưu & Áp dụng Wi-Fi');

        var customFormBox = E('div', {
            style: 'display: none; margin-top: 12px; padding-top: 12px; border-top: 1px dashed #cbd5e1;'
        }, [
            E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px; margin-bottom: 10px;' }, [
                E('span', { style: 'font-size: 12px; color: #475569;' }, 'Chỉnh riêng từng băng tần 2.4GHz / 5GHz hoặc dùng nút Mạng → Không dây để chỉnh sâu từng Radio (không bị ghi đè ngược lại).'),
                btnCopy2to5
            ]),
            E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(260px, 1fr)); gap: 12px;' }, [
                E('div', { style: 'background: #ffffff; border: 1px solid #e2e8f0; border-radius: 10px; padding: 10px 12px; display: flex; flex-direction: column; gap: 8px;' }, [
                    E('div', { style: 'font-size: 12.5px; font-weight: 800; color: #0369a1;' }, '📶 Băng tần 2.4GHz'),
                    E('div', {}, [
                        E('div', { style: 'font-size: 11.5px; font-weight: 700; color: #475569; margin-bottom: 3px;' }, 'Tên Wi-Fi 2.4G'),
                        inSsid2g
                    ]),
                    E('div', {}, [
                        E('div', { style: 'font-size: 11.5px; font-weight: 700; color: #475569; margin-bottom: 3px;' }, 'Chuẩn bảo mật 2.4G'),
                        selEnc2g
                    ]),
                    E('div', {}, [
                        E('div', { style: 'font-size: 11.5px; font-weight: 700; color: #475569; margin-bottom: 3px;' }, 'Mật khẩu 2.4G'),
                        key2Field.wrap
                    ])
                ]),
                E('div', { style: 'background: #ffffff; border: 1px solid #e2e8f0; border-radius: 10px; padding: 10px 12px; display: flex; flex-direction: column; gap: 8px;' }, [
                    E('div', { style: 'font-size: 12.5px; font-weight: 800; color: #1d4ed8;' }, '⚡ Băng tần 5GHz'),
                    E('div', {}, [
                        E('div', { style: 'font-size: 11.5px; font-weight: 700; color: #475569; margin-bottom: 3px;' }, 'Tên Wi-Fi 5G'),
                        inSsid5g
                    ]),
                    E('div', {}, [
                        E('div', { style: 'font-size: 11.5px; font-weight: 700; color: #475569; margin-bottom: 3px;' }, 'Chuẩn bảo mật 5G'),
                        selEnc5g
                    ]),
                    E('div', {}, [
                        E('div', { style: 'font-size: 11.5px; font-weight: 700; color: #475569; margin-bottom: 3px;' }, 'Mật khẩu 5G'),
                        key5Field.wrap
                    ])
                ])
            ]),
            E('div', { style: 'display: flex; justify-content: flex-end; margin-top: 12px;' }, [btnSaveWifi])
        ]);

        var customNodeWarn = E('div', {
            style: 'display: none; margin-top: 8px; padding: 8px 12px; border-radius: 10px; background: #fffbeb; border: 1px solid #fcd34d; color: #92400e; font-size: 12px; font-weight: 700;'
        }, ['⚠️ Node Phụ này đang ở chế độ Wi-Fi riêng (custom) nên tạm ngừng nhận Wi-Fi từ Router Chính. Bấm "🔄 Đồng bộ Router Chính" để đồng bộ lại.']);

        var wifiCard = E('div', {
            style: 'margin-top: 8px; border: 1px solid #e2e8f0; border-radius: 12px; padding: 12px 16px; background: #f8fafc;'
        }, [
            E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 10px;' }, [
                E('div', { style: 'display: flex; flex-direction: column; gap: 4px;' }, [
                    E('div', { style: 'font-weight: 800; font-size: 13.5px; color: #0f172a;' }, '📶 Cấu hình Wi-Fi Mesh'),
                    wifiSummaryEl
                ]),
                E('div', { style: 'display: flex; flex-wrap: wrap; gap: 6px; align-items: center;' }, [btnModeMaster, btnModeCustom, btnOpenWireless])
            ]),
            customNodeWarn,
            customFormBox
        ]);

        function updateWifiPanelVisibility() {
            var activeMode = uiSyncMode || (latestState && latestState.wifi && latestState.wifi.sync_mode) || 'master';
            var isCustom = (activeMode === 'custom');
            customFormBox.style.display = isCustom ? 'block' : 'none';
            btnModeMaster.style.background = !isCustom ? '#2563eb' : '#ffffff';
            btnModeMaster.style.color      = !isCustom ? '#ffffff' : '#334155';
            btnModeMaster.style.border     = !isCustom ? '1px solid #2563eb' : '1px solid #cbd5e1';
            btnModeCustom.style.background = isCustom ? '#0891b2' : '#ffffff';
            btnModeCustom.style.color      = isCustom ? '#ffffff' : '#334155';
            btnModeCustom.style.border     = isCustom ? '1px solid #0891b2' : '1px solid #cbd5e1';
        }

        function renderWifiSummary(w) {
            var wMode = (w && w.sync_mode) || 'master';
            var e2 = (w && w.enc_2g) || (w && w.encryption) || 'psk2';
            var e5 = (w && w.enc_5g) || (w && w.encryption) || 'psk2';
            while (wifiSummaryEl.firstChild) wifiSummaryEl.removeChild(wifiSummaryEl.firstChild);
            wifiSummaryEl.appendChild(E('span', {
                style: 'padding: 2px 8px; border-radius: 6px; background: ' + (wMode === 'custom' ? '#cffafe; color: #0e7490;' : '#dbeafe; color: #1d4ed8;') + ' font-weight: 800;'
            }, [wMode === 'custom' ? 'Tùy chỉnh riêng' : 'Đồng bộ Chính']));
            wifiSummaryEl.appendChild(E('span', { style: 'font-weight: 700;' }, ['2.4G: ' + ((w && w.ssid_2g) || '—') + ' (' + e2 + ')']));
            wifiSummaryEl.appendChild(E('span', { style: 'font-weight: 700;' }, ['5G: ' + ((w && w.ssid_5g) || '—') + ' (' + e5 + ')']));
        }

        var advExpanded = false;
        var advDirty = false;
        var chkRelayAp = E('input', { type: 'checkbox', change: function() { advDirty = true; } });
        var chkPreferRelay = E('input', { type: 'checkbox', change: function() { advDirty = true; } });
        var chkDonorUplink = E('input', { type: 'checkbox', change: function() { advDirty = true; } });
        var selTopology = E('select', {
            style: 'width: 100%; padding: 7px 10px; border: 1px solid #cbd5e1; border-radius: 8px; font-size: 12.5px; background: #fff; color: #0f172a;',
            change: function() { advDirty = true; }
        }, [
            E('option', { value: 'auto' }, '🔄 Tự động (1 Mạng Phẳng 192.168.1.x — giữ L3 nếu có WAN riêng)'),
            E('option', { value: 'flat_l2' }, '🌐 Luôn 1 Mạng Phẳng L2 (192.168.1.x thông suốt mọi Router)'),
            E('option', { value: 'l3_bonded' }, '🔀 Chia Mạng Riêng L3 (Router Phụ chạy DHCP & gộp WAN riêng)')
        ]);
        var inMeshSsid = E('input', {
            type: 'text', maxlength: '32', placeholder: 'DOANDUY_MESH',
            style: 'width: 100%; padding: 7px 10px; border: 1px solid #cbd5e1; border-radius: 8px; font-size: 13px; background: #fff; color: #0f172a;',
            input: function() { advDirty = true; }
        });
        var meshKeyField = makeKeyField(function() { advDirty = true; });
        var inMeshKey = meshKeyField.input;
        inMeshKey.placeholder = 'Để trống giữ nguyên (8-63 ký tự)';
        var defaultKeyHint = E('div', { style: 'font-size: 11.5px; color: #b45309; margin-top: 4px; display: none;' },
            ['⚠️ Đang dùng mã bảo mật mặc định chung — tự động đồng bộ Wi-Fi qua cụm Mesh bị tạm dừng vì lý do bảo mật. Hãy đặt mã cụm Mesh riêng (8-63 ký tự) trên các Router.']);
        var chkForceRotate = E('input', { type: 'checkbox' });
        var forceRotateWrap = E('label', { style: 'display: none; align-items: center; gap: 6px; font-size: 11.5px; color: #b91c1c; font-weight: 700; margin-top: 5px; cursor: pointer;' }, [
            chkForceRotate,
            E('span', {}, 'Xác nhận xoay khóa Backhaul AP ngay (áp dụng lên sóng phát hiện tại — hãy đổi đồng bộ trên các Router Phụ)')
        ]);

        var clientsBox = E('div', { style: 'font-size: 12.5px; color: #334155;' }, 'Bấm mở rộng hoặc Làm mới để xem thiết bị từng Node...');
        var logPre = E('pre', {
            style: 'margin: 0; padding: 10px 12px; border-radius: 10px; background: #0f172a; color: #e2e8f0; font-size: 11.5px; max-height: 200px; overflow: auto; white-space: pre-wrap; word-break: break-word;'
        }, 'Chưa có nhật ký...');

        var btnSaveCluster = E('button', {
            type: 'button', class: 'btn cbi-button cbi-button-apply',
            style: 'font-weight: 800; padding: 7px 16px; border-radius: 10px; font-size: 12.5px;',
            click: function() { saveClusterConfig(); }
        }, '💾 Lưu cấu hình cụm Mesh');

        var btnReloadDetails = E('button', {
            type: 'button', class: 'btn cbi-button',
            style: 'font-weight: 700; padding: 5px 12px; border-radius: 999px; font-size: 12px;',
            click: function() { refreshDetails(true); }
        }, '🔄 Làm mới chi tiết');

        var latestMeshDetails = null;
        var inpClientSearch = E('input', {
            type: 'text',
            class: 'cbi-input-text',
            placeholder: '🔍 Tìm thiết bị theo tên, IP hoặc MAC...',
            style: 'min-width: 220px; flex: 1; padding: 5px 10px; font-size: 12px;'
        });
        var chkOnlineOnly = E('input', { type: 'checkbox' });
        var clientCountBadge = E('span', { style: 'font-size: 11.5px; font-weight: 700; color: #475569;' }, '');

        var advBody = E('div', { style: 'display: none; margin-top: 12px; padding-top: 12px; border-top: 1px dashed #cbd5e1;' }, [
            E('div', { style: 'padding: 8px 12px; border-radius: 10px; background: #eff6ff; border: 1px solid #bfdbfe; color: #1e40af; font-size: 12px; margin-bottom: 12px;' },
                '💡 Mẹo Mesh Dây: Cắm cáp LAN từ Router Chính → cổng WAN Router Phụ để tự động ghép Mesh Dây Gigabit (tắt Wi-Fi Backhaul, giữ đồng bộ Wi-Fi).'),
            E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(260px, 1fr)); gap: 12px; margin-bottom: 12px;' }, [
                E('div', { style: 'background: #fff; border: 1px solid #e2e8f0; border-radius: 10px; padding: 10px 12px; display: flex; flex-direction: column; gap: 8px;' }, [
                    E('div', { style: 'font-size: 12.5px; font-weight: 800; color: #0f172a;' }, '📡 Tùy chọn tiếp sóng & tầng Mesh'),
                    E('label', { style: 'display: flex; align-items: center; gap: 8px; font-size: 12.5px; cursor: pointer;' }, [
                        chkRelayAp, E('span', {}, 'Bật trạm tiếp sóng đa tầng (_R Relay AP — hỗ trợ Tầng 2, 3, 4, 5)')
                    ]),
                    E('label', { style: 'display: flex; align-items: center; gap: 8px; font-size: 12.5px; cursor: pointer;' }, [
                        chkPreferRelay, E('span', {}, 'Ưu tiên nối tiếp qua Relay (_R) thay vì bắt sóng Chính yếu')
                    ]),
                    E('label', { style: 'display: flex; align-items: center; gap: 8px; font-size: 12.5px; font-weight: 700; color: #0f766e; cursor: pointer;' }, [
                        chkDonorUplink, E('span', {}, '🚀 Tự động góp 5G/WAN máy này vào Router Chính (Mesh 2 chiều + Gộp Băng Thông)')
                    ]),
                    E('div', { style: 'margin-top: 4px;' }, [
                        E('div', { style: 'font-size: 11.5px; font-weight: 700; color: #475569; margin-bottom: 3px;' }, 'Kiểu kết nối LAN giữa Router Chính & Phụ'),
                        selTopology
                    ])
                ]),
                E('div', { style: 'background: #fff; border: 1px solid #e2e8f0; border-radius: 10px; padding: 10px 12px; display: flex; flex-direction: column; gap: 8px;' }, [
                    E('div', { style: 'font-size: 12.5px; font-weight: 800; color: #0f172a;' }, '🔐 Định danh & Mã cụm Mesh (Backhaul)'),
                    E('div', {}, [
                        E('div', { style: 'font-size: 11.5px; font-weight: 700; color: #475569; margin-bottom: 3px;' }, 'Tên sóng Backhaul'),
                        inMeshSsid
                    ]),
                    E('div', {}, [
                        E('div', { style: 'font-size: 11.5px; font-weight: 700; color: #475569; margin-bottom: 3px;' }, 'Mã bảo mật cụm Mesh (đồng bộ giữa các Router)'),
                        meshKeyField.wrap,
                        defaultKeyHint,
                        forceRotateWrap
                    ])
                ])
            ]),
            E('div', { style: 'display: flex; justify-content: flex-end; gap: 8px; margin-bottom: 14px;' }, [btnSaveCluster]),
            E('div', { style: 'margin-bottom: 14px;' }, [
                E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px; margin-bottom: 8px;' }, [
                    E('span', { style: 'font-weight: 800; font-size: 13px; color: #0f172a;' }, '🖥️ Thiết bị kết nối theo từng Node'),
                    btnReloadDetails
                ]),
                E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap; align-items: center; margin-bottom: 8px;' }, [
                    inpClientSearch,
                    E('label', { style: 'display: inline-flex; align-items: center; gap: 4px; font-size: 12px; color: #334155; cursor: pointer;' }, [chkOnlineOnly, 'Chỉ Online']),
                    clientCountBadge
                ]),
                clientsBox
            ]),
            E('div', {}, [
                E('div', { style: 'font-weight: 800; font-size: 13px; color: #0f172a; margin-bottom: 6px;' }, '📜 Nhật ký Auto-Mesh gần nhất'),
                logPre
            ])
        ]);

        var btnToggleAdv = E('button', {
            type: 'button', class: 'btn cbi-button',
            style: 'font-weight: 800; padding: 5px 14px; border-radius: 999px; font-size: 12px; background: #fff; color: #0f172a; border: 1px solid #cbd5e1;',
            click: function() {
                advExpanded = !advExpanded;
                advBody.style.display = advExpanded ? 'block' : 'none';
                btnToggleAdv.textContent = advExpanded ? '⚙️ Thu gọn Cụm Mesh & Nhật ký ▴' : '⚙️ Nâng cao: Cụm Mesh, Thiết bị & Nhật ký ▾';
                if (advExpanded) refreshDetails(true);
            }
        }, '⚙️ Nâng cao: Cụm Mesh, Thiết bị & Nhật ký ▾');

        var advCard = E('div', {
            style: 'margin-top: 12px; padding: 12px 16px; border: 1px solid #e2e8f0; border-radius: 14px; background: #f8fafc;'
        }, [
            E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px;' }, [
                E('span', { style: 'font-size: 12.5px; color: #475569; font-weight: 700;' }, 'Quản trị nâng cao, Relay Tầng 2, Client từng Node & Mesh Dây'),
                btnToggleAdv
            ]),
            advBody
        ]);

        function renderFilteredClients() {
            while (clientsBox.firstChild) clientsBox.removeChild(clientsBox.firstChild);
            var groups = (latestMeshDetails && Array.isArray(latestMeshDetails.node_hosts)) ? latestMeshDetails.node_hosts : [];
            var q = String(inpClientSearch.value || '').trim().toLowerCase();
            var onlyOn = !!chkOnlineOnly.checked;
            var totalC = 0, matchC = 0;
            if (groups.length === 0) {
                clientCountBadge.textContent = '';
                clientsBox.appendChild(E('div', { style: 'color: #64748b; font-style: italic;' }, 'Chưa ghi nhận danh sách thiết bị con.'));
                return;
            }
            groups.forEach(function(g) {
                var hs = Array.isArray(g.hosts) ? g.hosts : [];
                totalC += hs.length;
                var filt = hs.filter(function(h) {
                    if (onlyOn && !h.online) return false;
                    if (!q) return true;
                    var hay = (String(h.name || '') + ' ' + String(h.ip || '') + ' ' + String(h.mac || '')).toLowerCase();
                    return hay.indexOf(q) !== -1;
                });
                matchC += filt.length;
                if ((q || onlyOn) && filt.length === 0) return;
                var box = E('div', { style: 'background: #fff; border: 1px solid #e2e8f0; border-radius: 10px; padding: 8px 12px; margin-bottom: 8px;' }, [
                    E('div', { style: 'font-weight: 800; font-size: 12.5px; color: #0f172a; margin-bottom: 6px;' },
                        [(g.role === 'controller' ? '👑 ' : '📡 ') + (g.model || g.name || 'Router') + ' (' + (g.ip || '') + ') — ' + filt.length + '/' + hs.length + ' thiết bị'])
                ]);
                if (filt.length === 0) {
                    box.appendChild(E('div', { style: 'font-size: 12px; color: #94a3b8;' }, 'Không có client đang cấp DHCP.'));
                } else {
                    filt.forEach(function(h) {
                        box.appendChild(E('div', { style: 'display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 4px 0; border-top: 1px solid #f1f5f9; font-size: 12px;' }, [
                            E('span', { style: 'font-weight: 700; color: #1e293b;' }, [(h.online ? '🟢 ' : '⚪ ') + (h.name || 'Thiết bị')]),
                            E('span', { style: 'font-family: monospace; color: #475569;' }, [(h.ip || '') + (h.mac ? (' • ' + h.mac) : '')])
                        ]));
                    });
                }
                clientsBox.appendChild(box);
            });
            clientCountBadge.textContent = matchC + '/' + totalC + ' máy';
            if (!clientsBox.firstChild) {
                clientsBox.appendChild(E('div', { style: 'color: #64748b; font-style: italic;' }, 'Không tìm thấy thiết bị khớp bộ lọc.'));
            }
        }
        inpClientSearch.addEventListener('input', renderFilteredClients);
        chkOnlineOnly.addEventListener('change', renderFilteredClients);

        function renderDetails(det) {
            if (!det || det.success === false) return;
            latestMeshDetails = det;
            var cfg = det.config || {};
            if (!advDirty) {
                chkRelayAp.checked = !!cfg.relay_ap;
                chkPreferRelay.checked = !!cfg.prefer_relay;
                chkDonorUplink.checked = !!cfg.donor_uplink;
                chkDonorUplink.dataset.donorMode = cfg.donor_mode || (cfg.donor_uplink ? '1' : '0');
                selTopology.value = cfg.topology || 'auto';
                inMeshSsid.value = cfg.mesh_ssid || 'DOANDUY_MESH';
                defaultKeyHint.style.display = (cfg.is_default_key || cfg.live_default_key) ? 'block' : 'none';
                forceRotateWrap.style.display = (cfg.key_rotation_pending || cfg.live_default_key) ? 'flex' : 'none';
                if (!cfg.key_rotation_pending && !cfg.live_default_key) chkForceRotate.checked = false;
            }
            renderFilteredClients();
            var logs = Array.isArray(det.logs) ? det.logs : [];
            logPre.textContent = logs.length > 0 ? logs.join('\n') : 'Chưa có log Auto-Mesh.';
        }

        function refreshDetails(force) {
            if (!advExpanded && !force) return Promise.resolve();
            return callMeshGetDetails().then(renderDetails).catch(function() {});
        }

        function saveClusterConfig() {
            var ssid = (inMeshSsid.value || '').trim();
            var key = inMeshKey.value || '';
            if (!ssid || ssid.length > 32) {
                notifyMesh('❌ Tên sóng Mesh phải từ 1 đến 32 ký tự!', 'error');
                return;
            }
            if (key.length > 0 && (key.length < 8 || key.length > 63)) {
                notifyMesh('❌ Mã bảo mật cụm Mesh phải từ 8 đến 63 ký tự!', 'error');
                return;
            }
            btnSaveCluster.disabled = true;
            btnSaveCluster.textContent = '⏳ Đang lưu...';
            var curDonorMode = chkDonorUplink.dataset.donorMode || 'auto';
            var nextDonorVal = chkDonorUplink.checked ? (curDonorMode === '1' ? '1' : 'auto') : '0';
            callMeshSetConfig(chkRelayAp.checked ? '1' : '0', chkPreferRelay.checked ? '1' : '0', ssid, key, true, !!chkForceRotate.checked, selTopology.value || 'auto', nextDonorVal).then(function(res) {
                btnSaveCluster.disabled = false;
                btnSaveCluster.textContent = '💾 Lưu cấu hình cụm Mesh';
                if (!res || res.success === false) {
                    notifyMesh('❌ ' + ((res && res.message) || 'Lưu cấu hình cụm Mesh thất bại'), 'error');
                    return;
                }
                advDirty = false;
                inMeshKey.value = '';
                chkForceRotate.checked = false;
                notifyMesh('✅ ' + res.message, res.key_rotation_pending ? 'warning' : 'info');
                setTimeout(refreshMesh, 1500);
                setTimeout(function() { refreshDetails(true); }, 2000);
            }).catch(function(err) {
                btnSaveCluster.disabled = false;
                btnSaveCluster.textContent = '💾 Lưu cấu hình cụm Mesh';
                notifyMesh('❌ ' + err, 'error');
            });
        }

        function applyMasterSync() {
            btnModeMaster.disabled = true;
            btnModeCustom.disabled = true;
            callMeshSetWifi('master', '', '', '', '', true, '', '', '', '', true, true).then(function(res) {
                btnModeMaster.disabled = false;
                btnModeCustom.disabled = false;
                if (res && res.success === false) {
                    notifyMesh('❌ ' + (res.message || 'Không thể bật đồng bộ Master'), 'error');
                    return;
                }
                uiSyncMode = 'master';
                wifiHold = { mode: 'master', until: Date.now() + 12000 };
                formDirty = false;
                if (latestState) {
                    latestState.wifi = Object.assign({}, latestState.wifi || {}, res || {}, { sync_mode: 'master' });
                    renderWifiSummary(latestState.wifi);
                }
                updateWifiPanelVisibility();
                notifyMesh('✅ ' + ((res && res.message) || 'Đã chuyển sang đồng bộ theo Router Chính'), 'info');
                setTimeout(refreshMesh, 1500);
                setTimeout(refreshMesh, 4500);
            }).catch(function(err) {
                btnModeMaster.disabled = false;
                btnModeCustom.disabled = false;
                notifyMesh('❌ ' + err, 'error');
            });
        }

        function saveCustomWifi() {
            var s2 = (inSsid2g.value || '').trim();
            var s5 = (inSsid5g.value || '').trim();
            var enc2 = selEnc2g.value || 'psk2';
            var enc5 = selEnc5g.value || 'psk2';
            var k2 = inKey2g.value || '';
            var k5 = inKey5g.value || '';
            var curW = (latestState && latestState.wifi) || {};
            var hasK2 = !!(curW.has_key_2g !== undefined ? curW.has_key_2g : curW.has_key);
            var hasK5 = !!(curW.has_key_5g !== undefined ? curW.has_key_5g : curW.has_key);

            if (!s2 && !s5) {
                notifyMesh('❌ Vui lòng nhập tên Wi-Fi!', 'error');
                return;
            }
            if (!s2) s2 = s5;
            if (!s5) s5 = s2;
            if (enc2 !== 'none' && k2.length > 0 && (k2.length < 8 || k2.length > 63)) {
                notifyMesh('❌ Mật khẩu Wi-Fi 2.4G phải từ 8 đến 63 ký tự!', 'error');
                return;
            }
            if (enc5 !== 'none' && k5.length > 0 && (k5.length < 8 || k5.length > 63)) {
                notifyMesh('❌ Mật khẩu Wi-Fi 5G phải từ 8 đến 63 ký tự!', 'error');
                return;
            }
            if (enc2 !== 'none' && k2.length === 0 && !hasK2) {
                notifyMesh('❌ Vui lòng nhập mật khẩu Wi-Fi 2.4G (8-63 ký tự)!', 'error');
                return;
            }
            if (enc5 !== 'none' && k5.length === 0 && !hasK5) {
                notifyMesh('❌ Vui lòng nhập mật khẩu Wi-Fi 5G (8-63 ký tự)!', 'error');
                return;
            }

            btnSaveWifi.disabled = true;
            btnSaveWifi.textContent = '⏳ Đang lưu...';
            callMeshSetWifi('custom', s2, s5, k5 || k2, enc5, true, enc2, enc5, k2, k5, true, true).then(function(res) {
                btnSaveWifi.disabled = false;
                btnSaveWifi.textContent = '💾 Lưu & Áp dụng Wi-Fi';
                if (!res || res.success === false) {
                    notifyMesh('❌ ' + ((res && res.message) || 'Lưu Wi-Fi thất bại'), 'error');
                    return;
                }
                uiSyncMode = 'custom';
                wifiHold = { mode: 'custom', ssid_2g: s2, ssid_5g: s5, until: Date.now() + 12000 };
                formDirty = false;
                inKey2g.value = '';
                inKey5g.value = '';
                if (latestState) {
                    latestState.wifi = {
                        sync_mode: 'custom',
                        ssid_2g: res.ssid_2g || s2,
                        ssid_5g: res.ssid_5g || s5,
                        enc_2g: res.enc_2g || enc2,
                        enc_5g: res.enc_5g || enc5,
                        encryption: res.encryption || enc5,
                        has_key: (enc2 !== 'none' || enc5 !== 'none'),
                        has_key_2g: (enc2 !== 'none'),
                        has_key_5g: (enc5 !== 'none')
                    };
                    renderWifiSummary(latestState.wifi);
                }
                updateWifiPanelVisibility();
                notifyMesh('✅ ' + res.message, 'info');
                setTimeout(refreshMesh, 1500);
                setTimeout(refreshMesh, 4500);
            }).catch(function(err) {
                btnSaveWifi.disabled = false;
                btnSaveWifi.textContent = '💾 Lưu & Áp dụng Wi-Fi';
                notifyMesh('❌ ' + err, 'error');
            });
        }

        function toggleMesh(action) {
            if (modeOpInFlight || pendingOpId) return;
            var isOff = (action === 'unmesh' || action === 'off' || action === 'standalone');
            var isOn = !isOff;
            if (isOff && latestState) {
                var curPeers = Array.isArray(latestState.peers) ? latestState.peers : [];
                var curRole = latestState.role || '';
                if (curPeers.length > 0 || curRole === 'node' || latestState.svc_mode === 'l2_node') {
                    var confirmMsg = (curRole === 'node' || latestState.svc_mode === 'l2_node')
                        ? 'Cảnh báo: Thiết bị này đang là Router Phụ. Tắt Auto-Mesh sẽ ngắt kết nối khỏi cụm và có thể làm mất truy cập từ xa vào IP hiện tại của máy phụ. Anh có chắc chắn muốn tắt Mesh không?'
                        : 'Tắt Auto-Mesh sẽ ngắt liên kết Mesh và chuyển thiết bị này về chế độ Router Độc lập (không Mesh). Anh có chắc chắn muốn tắt Mesh không?';
                    var okOff = window.confirm(confirmMsg);
                    if (!okOff) {
                        selRoleMode.value = committedMode;
                        syncRoleApplyUi();
                        return;
                    }
                }
            }
            pendingOpId = null;
            modeOpInFlight = true;
            opErrorBanner.style.display = 'none';
            opErrorBanner.textContent = '';
            selRoleMode.disabled = true;
            btnOn.disabled = true;
            btnApplyRole.disabled = true;
            statusPill.textContent = isOff ? '⏳ Đang tắt Mesh (chuyển Router độc lập)...' : (action === 'controller' ? '⏳ Đang chuyển sang Router Chính...' : (action === 'node' ? '⏳ Đang chuyển sang Router Phụ...' : (action === 'pair' ? '⏳ Đang mở cửa sổ ghép thêm Router (3p)...' : '⏳ Đang bật chế độ Auto-Mesh...')));
            statusPill.style.background = '#e0f2fe';
            statusPill.style.color = '#0369a1';

            function finish() {
                modeOpInFlight = false;
                var lockNow = !!(pendingOpId || latestIsR1Tunnel);
                selRoleMode.disabled = lockNow;
                btnOn.disabled = lockNow;
                btnApplyRole.disabled = lockNow;
            }

            function showOpError(msg) {
                var txt = msg || 'Thao tác Mesh thất bại';
                opErrorBanner.textContent = '❌ ' + txt;
                opErrorBanner.style.display = 'block';
                notifyMesh('❌ ' + txt, 'error');
            }

            function pollOpCompletion(opId, triesLeft) {
                if (pendingOpId !== opId) return;
                callMeshStatus(opId).then(function(st) {
                    if (pendingOpId !== opId) return;
                    var op = st && st.last_op;
                    if (op && op.op_id === opId && op.done) {
                        pendingOpId = null;
                        finish();
                        if (op.success) {
                            roleDirty = false;
                            if (op.applied_ip && action === 'node') {
                                notifyMesh('✅ Đã chuyển Router Phụ (IP áp dụng: ' + op.applied_ip + ')', 'info');
                            }
                            renderState(st);
                        } else {
                            showOpError(op.message || 'Lệnh đổi chế độ Mesh không thực thi được (đang bận hoặc lỗi khóa)');
                            renderState(st);
                        }
                        return;
                    }
                    if (!op || op.op_id !== opId || op.missing) {
                        if (triesLeft <= 20) {
                            pendingOpId = null;
                            finish();
                            notifyMesh('⚠️ Không tìm thấy bản ghi trạng thái lệnh Mesh (' + opId + ') — kiểm tra lại trạng thái hiện tại.', 'warning');
                            refreshMesh();
                            return;
                        }
                    }
                    if (triesLeft <= 0) {
                        pendingOpId = null;
                        finish();
                        notifyMesh('⚠️ Chưa nhận xác nhận hoàn tất lệnh Mesh trong 25 giây — kiểm tra lại trạng thái hiện tại.', 'warning');
                        refreshMesh();
                        return;
                    }
                    setTimeout(function() { pollOpCompletion(opId, triesLeft - 1); }, 1000);
                }).catch(function() {
                    if (pendingOpId !== opId) return;
                    if (triesLeft <= 0) {
                        pendingOpId = null;
                        finish();
                        refreshMesh();
                        return;
                    }
                    setTimeout(function() { pollOpCompletion(opId, triesLeft - 1); }, 1000);
                });
            }

            callMeshSetMode(action, '').then(function(res) {
                if (res && res.success === false) {
                    finish();
                    showOpError(res.message || 'Thao tác Mesh thất bại');
                    refreshMesh();
                    return;
                }
                if (res && res.pending && res.op_id) {
                    pendingOpId = res.op_id;
                    statusPill.textContent = '⏳ ' + (res.message || 'Đang áp dụng thay đổi Mesh...');
                    statusPill.style.background = '#e0f2fe';
                    statusPill.style.color = '#0369a1';
                    setTimeout(function() { pollOpCompletion(res.op_id, 25); }, 1000);
                    return;
                }
                finish();
                roleDirty = false;
                refreshMesh();
            }).catch(function(err) {
                finish();
                showOpError(err);
                refreshMesh();
            });
        }

        function renderState(st) {
            latestState = st;
            if (st && st.success !== false) {
                var replacedAny = false;
                var seenMacIps = Object.create(null);
                function checkNodeMac(ip, mac) {
                    if (!isValidIpv4(ip)) return;
                    var cleanIp = String(ip).trim();
                    var cleanMac = String(mac || '').trim().toLowerCase();
                    seenMacIps[cleanIp] = true;
                    if (lastPeerMacByIp[cleanIp] && cleanMac && lastPeerMacByIp[cleanIp] !== cleanMac) {
                        delete fleetVitals[cleanIp];
                        ipReplaceEpoch[cleanIp] = (ipReplaceEpoch[cleanIp] || 0) + 1;
                        replacedAny = true;
                    }
                    if (cleanMac) lastPeerMacByIp[cleanIp] = cleanMac;
                }
                if (st.role !== 'node') checkNodeMac(st.local_ip, st.local_mac);
                if (Array.isArray(st.peers)) {
                    for (var mi = 0; mi < st.peers.length; mi++) {
                        if (st.peers[mi]) checkNodeMac(st.peers[mi].ip, st.peers[mi].mac);
                    }
                }
                if (replacedAny) {
                    lastVitalsTs = 0;
                    refreshVitalsOnDemand(true);
                }
            }
            while (treeStage.firstChild) treeStage.removeChild(treeStage.firstChild);

            if (!st || st.success === false) {
                statusPill.textContent = '⚠️ Chưa sẵn sàng';
                return;
            }

            var peers       = Array.isArray(st.peers) ? st.peers : [];
            var role        = st.role || 'searching_node';
            var isSearching = !!st.searching;
            var isAutoIdle  = !!st.auto_idle;
            var isR1Tunnel  = !!st.r1_lan_tunnel_active;
            latestIsR1Tunnel = isR1Tunnel;
            var rawLocalIp  = isValidIpv4(st.local_ip) ? String(st.local_ip).trim() : '';
            var rawMasterIp = isValidIpv4(st.master_ip) ? String(st.master_ip).trim() : '';
            var remSec      = Number(st.search_remaining) || 0;
            var remTxt      = remSec > 0 ? (' (' + Math.floor(remSec / 60) + 'p' + (remSec % 60 < 10 ? '0' : '') + (remSec % 60) + 's)') : '';
            var hasExplicitCfgEn = (st.cfg_enabled !== undefined && st.cfg_enabled !== null);
            var rawCfgEn = hasExplicitCfgEn ? st.cfg_enabled : st.enabled;
            var isCfgOff = (String(st.cfg_mode || '') === 'standalone') ||
                (hasExplicitCfgEn && (rawCfgEn === false || rawCfgEn === 0 || rawCfgEn === '0')) ||
                (!hasExplicitCfgEn && !isAutoIdle && !isR1Tunnel && (rawCfgEn === false || rawCfgEn === 0 || rawCfgEn === '0'));
            var cfgEnabled = !isCfgOff;
            var isEnabled  = (cfgEnabled && !isAutoIdle && role !== 'standalone') || isR1Tunnel;
            committedMode  = !cfgEnabled ? 'off' : ((st.cfg_mode === 'controller' || st.cfg_mode === 'node') ? st.cfg_mode : 'auto');

            // Identity badge (model + validated IPv4 only — never fabricate IP)
            var localVitals = rawLocalIp ? (fleetVitals[rawLocalIp] || null) : null;
            var isGenericFn = (matcher && typeof matcher.isGenericOrEmptyLabel === 'function') ? matcher.isGenericOrEmptyLabel : function(s) { return !s; };
            var devLabel = (!isGenericFn(st.board_model) ? st.board_model : '')
                || (localVitals && !isGenericFn(localVitals.board_model) ? localVitals.board_model : '')
                || st.local_name || 'Router';
            devChip.className = 'dd-mesh-dev-chip' + (role === 'controller' ? ' is-master' : '');
            devModelSpan.textContent = (role === 'controller' ? '👑 ' : '📍 ') + devLabel;
            if (rawLocalIp) {
                devSepSpan.style.display = 'inline';
                devIpSpan.style.display = 'inline';
                devIpSpan.textContent = rawLocalIp;
                devChip.title = devLabel + ' · ' + rawLocalIp;
            } else {
                devSepSpan.style.display = 'none';
                devIpSpan.style.display = 'none';
                devIpSpan.textContent = '';
                devChip.title = devLabel;
            }

            r1TunnelBanner.style.display = isR1Tunnel ? 'block' : 'none';
            if (isEnabled && !isAutoIdle && !isR1Tunnel) {
                var isL2Active = (st.svc_mode === 'l2_node') || (role === 'controller' && (st.topology || 'auto') !== 'l3_bonded');
                var rawSubnet = (typeof st.lan_subnet === 'string' && /^\d{1,3}(?:\.\d{1,3}){3}\/\d{1,2}$/.test(st.lan_subnet.trim())) ? st.lan_subnet.trim() : '';
                topoPill.style.display = 'inline-block';
                topoPill.textContent = isL2Active ? (rawSubnet ? ('🌐 Mạng phẳng ' + rawSubnet) : '🌐 Mạng phẳng L2') : '🔀 Mạng riêng L3';
                topoPill.style.background = isL2Active ? '#ecfeff' : '#fef3c7';
                topoPill.style.color = isL2Active ? '#0e7490' : '#b45309';
                topoPill.style.borderColor = isL2Active ? '#a5f3fc' : '#fcd34d';
            } else {
                topoPill.style.display = 'none';
            }

            var controlsLocked = !!(modeOpInFlight || pendingOpId || isR1Tunnel);
            selRoleMode.disabled = controlsLocked;
            btnApplyRole.disabled = controlsLocked;
            btnOn.disabled = controlsLocked;

            if (isR1Tunnel) {
                btnOn.style.display = 'none';
                btnGoMaster.style.display = 'none';
            } else if (!cfgEnabled) {
                btnOnAction = 'auto';
                btnOn.textContent = '🟢 Bật Auto-Mesh';
                btnOn.style.display = '';
                btnGoMaster.style.display = 'none';
            } else if (role === 'controller') {
                btnOnAction = 'pair';
                btnOn.textContent = (peers.length > 0 && isEnabled) ? '+ Ghép thêm Router (3p)' : '+ Ghép Mesh (3p)';
                btnOn.style.display = '';
                btnGoMaster.style.display = 'none';
            } else if (role === 'node') {
                btnOn.style.display = 'none';
                if (peers.length > 0 && !isSearching && rawMasterIp && rawMasterIp !== rawLocalIp) {
                    var goProto = (typeof window !== 'undefined' && window.location && window.location.protocol === 'https:') ? 'https:' : 'http:';
                    btnGoMaster.href = goProto + '//' + rawMasterIp + '/cgi-bin/luci/admin/modem/control';
                    btnGoMaster.title = 'Mở trang quản trị Router Chính (' + rawMasterIp + ')';
                    btnGoMaster.style.display = 'inline-flex';
                } else {
                    btnGoMaster.style.display = 'none';
                }
            } else {
                btnGoMaster.style.display = 'none';
                if (isAutoIdle) {
                    btnOnAction = 'pair';
                    btnOn.textContent = '+ Ghép Mesh (3p)';
                    btnOn.style.display = '';
                } else {
                    btnOn.style.display = 'none';
                }
            }

            if (pendingOpId || modeOpInFlight) {
                statusPill.textContent = '⏳ Đang áp dụng thay đổi Mesh...';
                statusPill.style.background = '#e0f2fe';
                statusPill.style.color = '#0369a1';
            } else if (!cfgEnabled && !isR1Tunnel) {
                statusPill.textContent = '🚫 Router độc lập — Đã tắt Mesh';
                statusPill.style.background = '#f1f5f9';
                statusPill.style.color = '#475569';
            } else if (role === 'controller' && peers.length > 0 && isSearching) {
                statusPill.textContent = '📡 Giữ ' + peers.length + ' phụ • Tìm thêm Node' + remTxt;
                statusPill.style.background = '#dbeafe';
                statusPill.style.color = '#1d4ed8';
            } else if (role === 'controller' && peers.length > 0) {
                statusPill.textContent = (st.cfg_mode === 'controller' ? '👑 Router Chính (Cố định) — ' : '🟢 Tự động Mesh — ') + 'Đang kết nối ' + peers.length + ' Router Phụ';
                statusPill.style.background = '#dcfce7';
                statusPill.style.color = '#15803d';
            } else if (role === 'node' && peers.length > 0) {
                statusPill.textContent = (st.cfg_mode === 'node' ? '📡 Router Phụ (Cố định) — ' : '🟢 Tự động Mesh — ') + 'Đã kết nối Router Chính';
                statusPill.style.background = '#dcfce7';
                statusPill.style.color = '#15803d';
            } else if (isR1Tunnel) {
                statusPill.textContent = '🔵 Đang chạy L2 Tunnel (r1_lan_tunnel)';
                statusPill.style.background = '#e0e7ff';
                statusPill.style.color = '#3730a3';
            } else if (isAutoIdle && cfgEnabled) {
                statusPill.textContent = '⚪ Tự động Mesh — Chưa ghép nối (Tự nghỉ sau 10p)';
                statusPill.style.background = '#f1f5f9';
                statusPill.style.color = '#64748b';
            } else if (role === 'controller') {
                statusPill.textContent = remSec > 0 ? ('📡 Sẵn sàng ghép Mesh' + remTxt) : '🟢 Chạy ẩn liên tục • Sẵn sàng ghép Mesh';
                statusPill.style.background = remSec > 0 ? '#dbeafe' : '#dcfce7';
                statusPill.style.color = remSec > 0 ? '#1d4ed8' : '#15803d';
            } else if (role === 'searching_node' || isSearching) {
                statusPill.textContent = remSec > 0 ? ('📡 Đang tìm Router Chính...' + remTxt) : '📡 Chạy ẩn liên tục • Tự tìm Router Chính';
                statusPill.style.background = '#dbeafe';
                statusPill.style.color = '#1d4ed8';
            } else if (role === 'node') {
                statusPill.textContent = '🟡 Chờ kết nối lại Router Chính';
                statusPill.style.background = '#fef3c7';
                statusPill.style.color = '#b45309';
            } else {
                statusPill.textContent = '⚪ Tự động Mesh — Chưa ghép nối';
                statusPill.style.background = '#f1f5f9';
                statusPill.style.color = '#64748b';
            }

            // Update Wi-Fi summary chips & populate form only if user isn't editing or holding optimistic apply
            var w = st.wifi || {};
            var wMode = w.sync_mode || 'master';
            if (wifiHold) {
                var holdMatched = (wMode === wifiHold.mode) && (wMode !== 'custom' || (w.ssid_2g === wifiHold.ssid_2g && w.ssid_5g === wifiHold.ssid_5g));
                if (holdMatched || Date.now() >= wifiHold.until) {
                    wifiHold = null;
                } else {
                    wMode = wifiHold.mode;
                    if (wifiHold.mode === 'custom') {
                        w = Object.assign({}, w, { sync_mode: 'custom', ssid_2g: wifiHold.ssid_2g, ssid_5g: wifiHold.ssid_5g });
                    } else {
                        w = Object.assign({}, w, { sync_mode: 'master' });
                    }
                }
            }
            renderWifiSummary(w);
            customNodeWarn.style.display = (role === 'node' && wMode === 'custom') ? 'block' : 'none';
            if (!roleDirty && !pendingOpId && !modeOpInFlight) {
                selRoleMode.value = committedMode;
            }
            syncRoleApplyUi();

            if (!formDirty) {
                uiSyncMode = wMode;
                inSsid2g.value = w.ssid_2g || '';
                inSsid5g.value = w.ssid_5g || '';
                var e2 = w.enc_2g || w.encryption || 'psk2';
                var e5 = w.enc_5g || w.encryption || 'psk2';
                selEnc2g.value = e2;
                selEnc5g.value = e5;
                inKey2g.disabled = (e2 === 'none');
                inKey5g.disabled = (e5 === 'none');
                var hk2 = (w.has_key_2g !== undefined) ? w.has_key_2g : w.has_key;
                var hk5 = (w.has_key_5g !== undefined) ? w.has_key_5g : w.has_key;
                inKey2g.placeholder = hk2 ? 'Để trống nếu giữ mật khẩu 2.4G hiện tại' : 'Nhập mật khẩu 2.4G (8-63 ký tự)';
                inKey5g.placeholder = hk5 ? 'Để trống nếu giữ mật khẩu 5G hiện tại' : 'Nhập mật khẩu 5G (8-63 ký tự)';
            }
            updateWifiPanelVisibility();

            var currentIp = rawLocalIp || '__local__';
            var masterIp  = rawMasterIp || (role === 'node' ? '__master__' : currentIp);

            // Khi người dùng tắt Mesh (chế độ Router Độc lập) -> Hiện rõ 1 thẻ Router Độc lập
            if (!cfgEnabled && !isR1Tunnel) {
                var standaloneTree = E('div', { class: 'dd-tree' }, [
                    E('ul', {}, [
                        E('li', {}, [
                            createVisualNodeBox({
                                isPrimary: false,
                                isSearching: false,
                                isActive: true,
                                isCurrent: true,
                                roleText: 'ROUTER ĐỘC LẬP (KHÔNG MESH)',
                                model: st.board_model || 'Router DOANDUY',
                                ip: rawLocalIp,
                                vitals: rawLocalIp ? (fleetVitals[rawLocalIp] || null) : null,
                                uid: 'standalone_self'
                            })
                        ])
                    ])
                ]);
                treeStage.appendChild(E('div', { class: 'dd-tree-zoomwrap' }, [standaloneTree]));
                if (viewMode === '2d') scheduleFit2dTree();
                if (viewMode === '3d') {
                    var saCtrl3d = ensure3dController();
                    if (saCtrl3d) saCtrl3d.update(st, fleetVitals);
                }
                return;
            }

            // Nếu máy chưa có mạng đang tự dò sóng (chưa ghép vào 192.168.1.1) -> Hiện đúng 1 hình Router ở chính giữa
            if (role === 'searching_node' && peers.length === 0) {
                var singleTree = E('div', { class: 'dd-tree' }, [
                    E('ul', {}, [
                        E('li', {}, [
                            createVisualNodeBox({
                                isPrimary: false,
                                isSearching: true,
                                isActive: true,
                                isCurrent: true,
                                roleText: 'ĐANG DÒ MESH',
                                model: st.board_model || 'Router DOANDUY',
                                ip: currentIp,
                                uid: 'searching_self'
                            })
                        ])
                    ])
                ]);
                treeStage.appendChild(E('div', { class: 'dd-tree-zoomwrap' }, [singleTree]));
                if (viewMode === '2d') scheduleFit2dTree();
                if (viewMode === '3d') {
                    var sCtrl3d = ensure3dController();
                    if (sCtrl3d) sCtrl3d.update(st, fleetVitals);
                }
                return;
            }

            // Gom nhóm các Router Phụ theo tầng (parent_ip) và sắp xếp IP tăng dần .10, .11, .12, .13, .14...
            var validIps = {};
            validIps[masterIp] = true;
            peers.forEach(function(p) {
                if (p && p.ip) validIps[p.ip] = true;
            });

            var sortedPeers = peers.slice().sort(function(a, b) {
                var oa = parseInt(String(a.ip || '0').split('.').pop(), 10) || 0;
                var ob = parseInt(String(b.ip || '0').split('.').pop(), 10) || 0;
                return oa - ob;
            });

            var childrenMap = {};
            sortedPeers.forEach(function(p) {
                if (!p || !p.ip) return;
                var pv = fleetVitals[p.ip] || null;
                var pModel = p.model || 'Router Phụ';
                if (matcher && typeof matcher.isGenericOrEmptyLabel === 'function' && matcher.isGenericOrEmptyLabel(pModel) && pv && pv.board_model && !matcher.isGenericOrEmptyLabel(pv.board_model)) {
                    pModel = pv.board_model;
                }
                var par = (p.parent_ip && validIps[p.parent_ip] && p.parent_ip !== p.ip) ? p.parent_ip : masterIp;
                var tdVal = (par !== masterIp) ? Math.max(2, Number(p.tier_depth || 2)) : Number(p.tier_depth || 1);
                if (!childrenMap[par]) childrenMap[par] = [];
                childrenMap[par].push({
                    isPrimary: false,
                    isSearching: false,
                    isActive: true,
                    roleText: tdVal >= 2 ? ('ROUTER PHỤ TẦNG ' + tdVal) : 'ROUTER PHỤ',
                    model: pModel,
                    ip: p.ip,
                    signal: p.signal || '',
                    tq: Number(p.tq || 0),
                    tierDepth: tdVal,
                    donorSlotId: Number(p.donor_slot_id || 0),
                    relayAp: !!p.relay_ap,
                    vitals: pv,
                    onNodeAction: handleNodeAction
                });
            });

            if (role === 'node' && sortedPeers.length === 0 && currentIp !== masterIp) {
                childrenMap[masterIp] = childrenMap[masterIp] || [];
                childrenMap[masterIp].push({
                    isPrimary: false,
                    isSearching: false,
                    isActive: false,
                    roleText: 'ROUTER PHỤ',
                    model: st.board_model || 'Router Phụ',
                    ip: currentIp,
                    signal: isR1Tunnel ? 'L2 Tunnel (chưa thông)' : 'Chờ kết nối',
                    vitals: fleetVitals[currentIp] || null,
                    onNodeAction: handleNodeAction
                });
            }

            var rootIp = (role === 'node' ? masterIp : currentIp);
            var rootV = fleetVitals[rootIp] || null;
            var rootModel = (role === 'node' ? st.master_model : st.board_model) || 'Router Chính';
            if (matcher && typeof matcher.isGenericOrEmptyLabel === 'function' && matcher.isGenericOrEmptyLabel(rootModel) && rootV && rootV.board_model && !matcher.isGenericOrEmptyLabel(rootV.board_model)) {
                rootModel = rootV.board_model;
            }
            var rootNode = {
                isPrimary: true,
                isSearching: isSearching && peers.length === 0,
                isActive: isEnabled || !!st.has_internet,
                roleText: 'ROUTER CHÍNH',
                model: rootModel,
                ip: rootIp,
                vitals: rootV,
                onNodeAction: handleNodeAction
            };

            var rootTree = E('div', { class: 'dd-tree' }, [
                E('ul', {}, [
                    buildSubtreeLi(rootNode, childrenMap, currentIp, 'root')
                ])
            ]);

            treeStage.appendChild(E('div', { class: 'dd-tree-zoomwrap' }, [rootTree]));
            if (viewMode === '2d') scheduleFit2dTree();
            if (viewMode === '3d') {
                var ctrl3d = ensure3dController();
                if (ctrl3d) ctrl3d.update(st, fleetVitals);
            }
        }

        function handleNodeAction(ip, action) {
            if (!isValidIpv4(ip)) return;
            callMeshNodeAction(String(ip).trim(), action).then(function(r) {
                notifyMesh((r && r.success ? '✅ ' : '❌ ') + ((r && r.message) || 'Đã gửi lệnh'), (r && r.success) ? 'info' : 'error');
            }).catch(function(e) {
                notifyMesh('❌ Lỗi điều khiển Node: ' + String(e && e.message || e), 'error');
            });
        }

        function hasMissingPeerVitals() {
            if (!latestState) return false;
            var role = latestState.role || '';
            var curIp = isValidIpv4(latestState.local_ip) ? String(latestState.local_ip).trim() : '';
            var mIp = isValidIpv4(latestState.master_ip) ? String(latestState.master_ip).trim() : '';
            if (role === 'node' && mIp && !fleetVitals[mIp]) return true;
            if (curIp && !fleetVitals[curIp]) return true;
            var ps = Array.isArray(latestState.peers) ? latestState.peers : [];
            for (var i = 0; i < ps.length; i++) {
                if (ps[i] && isValidIpv4(ps[i].ip) && !fleetVitals[String(ps[i].ip).trim()]) return true;
            }
            return false;
        }

        function refreshVitalsOnDemand(force) {
            var now = Date.now();
            var needImmediate = !!force || hasMissingPeerVitals();
            var minGap = needImmediate ? 2000 : 15000;
            if (lastVitalsTs && (now - lastVitalsTs) < minGap) return;
            lastVitalsTs = now;
            var reqEpoch = ++vitalsEpoch;
            var macSnap = Object.assign({}, lastPeerMacByIp);
            var ipEpochSnap = Object.assign({}, ipReplaceEpoch);
            callMeshGetVitals().then(function(r) {
                if (meshDestroyed || !r || !Array.isArray(r.nodes)) return;
                if (reqEpoch < lastAppliedVitalsEpoch) return;
                lastAppliedVitalsEpoch = reqEpoch;
                var nextVitals = {};
                r.nodes.forEach(function(n) {
                    if (!n || !n.ip) return;
                    var nip = String(n.ip).trim();
                    if ((ipReplaceEpoch[nip] || 0) !== (ipEpochSnap[nip] || 0)) return;
                    var curMac = lastPeerMacByIp[nip] || '';
                    var snapMac = macSnap[nip] || '';
                    if (curMac && snapMac && curMac !== snapMac) return;
                    var entry = Object.assign({}, n);
                    if (snapMac) entry._mac = snapMac;
                    nextVitals[nip] = entry;
                });
                fleetVitals = nextVitals;
                if (latestState) renderState(latestState);
            }).catch(function() {});
        }

        function refreshMesh() {
            refreshVitalsOnDemand(false);
            return callMeshStatus('').then(function(st) {
                if (meshDestroyed) return;
                renderState(st);
                if (hasMissingPeerVitals()) refreshVitalsOnDemand(false);
            }).catch(function() {});
        }

        var isMeshFullscreen = false;

        var btnExitFs = E('button', {
            type: 'button',
            class: 'dd-mesh-btn-fs is-enter',
            title: 'Phóng toàn màn hình không gian Mesh',
            click: function() { setMeshFullscreen(!isMeshFullscreen); }
        }, '⛶ Toàn màn hình');

        var topbarEl = E('div', { class: 'dd-mesh-topbar' }, [
            E('div', { class: 'dd-mesh-tb-left' }, [
                devChip,
                statusPill,
                topoPill
            ]),
            E('div', { class: 'dd-mesh-tb-right' }, [
                viewToggleWrap,
                zoom2dWrap,
                selRoleMode,
                btnApplyRole,
                btnOn,
                btnGoMaster,
                btnExitFs
            ])
        ]);

        var meshNoticeBanner = E('div', {
            style: 'display: none; margin-top: 8px; padding: 8px 12px; border-radius: 10px; font-size: 12.5px; font-weight: 700; border: 1px solid #93c5fd; background: #eff6ff; color: #1e40af; cursor: pointer;',
            title: 'Bấm để ẩn thông báo',
            click: function() { meshNoticeBanner.style.display = 'none'; }
        }, '');

        function notifyMesh(msg, kind) {
            var txt = String(msg || '');
            if (ui && typeof ui.addNotification === 'function') {
                try { ui.addNotification(null, E('p', {}, [txt]), kind || 'info'); } catch (e) {}
            }
            if (isMeshFullscreen && meshNoticeBanner) {
                meshNoticeBanner.textContent = txt;
                meshNoticeBanner.style.display = 'block';
                if (kind === 'error') {
                    meshNoticeBanner.style.borderColor = '#fca5a5';
                    meshNoticeBanner.style.background = '#fef2f2';
                    meshNoticeBanner.style.color = '#b91c1c';
                } else if (kind === 'warning') {
                    meshNoticeBanner.style.borderColor = '#fcd34d';
                    meshNoticeBanner.style.background = '#fffbeb';
                    meshNoticeBanner.style.color = '#92400e';
                } else {
                    meshNoticeBanner.style.borderColor = '#86efac';
                    meshNoticeBanner.style.background = '#f0fdf4';
                    meshNoticeBanner.style.color = '#166534';
                }
            }
        }

        var meshShell = E('div', {
            class: 'dd-mesh-pane-shell'
        }, [
            E('div', { class: 'dd-mesh-workspace' }, [
                topbarEl,
                meshNoticeBanner,
                r1TunnelBanner,
                opErrorBanner,
                treeStage,
                mesh3dStage,
                wifiCard,
                advCard
            ])
        ]);

        var meshShellAnchor = E('div', { style: 'display: none;' });
        var pane = E('div', { style: 'display: none;' }, [meshShell, meshShellAnchor]);

        function syncFullscreenPortal() {
            if (typeof document === 'undefined' || !document.body) return;
            var body = document.body;
            var paneMounted = (typeof body.contains === 'function') ? body.contains(pane) : true;
            var wantPortal = !meshDestroyed && isMeshFullscreen && (pane.style.display !== 'none') && paneMounted;
            if (wantPortal) {
                if (meshShell.parentNode !== body) {
                    body.appendChild(meshShell);
                }
            } else if (meshDestroyed) {
                if (meshShell.parentNode === body && typeof body.removeChild === 'function') {
                    body.removeChild(meshShell);
                }
            } else if (meshShell.parentNode !== pane) {
                if (typeof pane.insertBefore === 'function' && meshShellAnchor.parentNode === pane) {
                    pane.insertBefore(meshShell, meshShellAnchor);
                } else {
                    pane.appendChild(meshShell);
                }
            }
        }

        function syncBodyScrollLock() {
            if (typeof document === 'undefined' || !document.body) return;
            var visible = (pane.style.display !== 'none') && !meshDestroyed;
            var lock = isMeshFullscreen && visible;
            if (document.body.classList && document.body.classList.toggle) {
                document.body.classList.toggle('dd-mesh-fs-lock', lock);
            } else {
                var cur = String(document.body.className || '').replace(/\bdd-mesh-fs-lock\b/g, '').trim();
                document.body.className = lock ? (cur ? (cur + ' dd-mesh-fs-lock') : 'dd-mesh-fs-lock') : cur;
            }
        }

        function setMeshFullscreen(nextOn) {
            isMeshFullscreen = !!nextOn;
            meshShell.className = isMeshFullscreen ? 'dd-mesh-pane-shell is-fullscreen' : 'dd-mesh-pane-shell';
            btnExitFs.className = isMeshFullscreen ? 'dd-mesh-btn-fs is-exit' : 'dd-mesh-btn-fs is-enter';
            btnExitFs.textContent = isMeshFullscreen ? '✕ Thoát toàn màn hình' : '⛶ Toàn màn hình';
            btnExitFs.title = isMeshFullscreen
                ? 'Thu gọn về khung tab bình thường (Phím tắt: ESC)'
                : 'Phóng toàn màn hình không gian Mesh';
            if (!isMeshFullscreen && meshNoticeBanner) meshNoticeBanner.style.display = 'none';
            syncFullscreenPortal();
            syncBodyScrollLock();
            if (mesh3dCtrl && typeof mesh3dCtrl.syncOuterFullscreenUi === 'function') {
                mesh3dCtrl.syncOuterFullscreenUi(isMeshFullscreen);
            }
            resetViewScroll();
            scheduleLayoutSettle();
        }

        function isLuciModalOpen() {
            if (typeof document === 'undefined') return false;
            if (document.body && document.body.classList && typeof document.body.classList.contains === 'function' && document.body.classList.contains('modal-overlay-active')) {
                return true;
            }
            if (typeof document.getElementById === 'function') {
                var mo = document.getElementById('modal_overlay');
                if (mo && mo.style && mo.style.display !== 'none' && (mo.offsetHeight > 0 || (mo.classList && mo.classList.contains && mo.classList.contains('active')))) {
                    return true;
                }
            }
            return false;
        }

        function hasOpenInner3dEscapeTarget() {
            if (viewMode !== '3d') return false;
            if (mesh3dCtrl && typeof mesh3dCtrl.hasOpenEscapeTarget === 'function') {
                return !!mesh3dCtrl.hasOpenEscapeTarget();
            }
            if (!mesh3dStage || typeof mesh3dStage.querySelector !== 'function') return false;
            var innerFs = mesh3dStage.querySelector('.dd-m3d-root.is-fs-fallback');
            if (innerFs) return true;
            var innerIns = mesh3dStage.querySelector('.dd-m3d-inspector');
            if (innerIns && innerIns.style && innerIns.style.display !== 'none') return true;
            return false;
        }

        function onMeshKeyDown(ev) {
            if (!ev || ev.key !== 'Escape') return;
            if (!isMeshFullscreen || pane.style.display === 'none') return;
            if (ev._ddMeshHandled) return;
            if (isLuciModalOpen()) return;
            if (hasOpenInner3dEscapeTarget()) return;
            setMeshFullscreen(false);
        }

        function onMeshWindowResize() {
            if (meshDestroyed || pane.style.display === 'none') return;
            if (viewMode === '2d') scheduleFit2dTree();
        }

        if (typeof document !== 'undefined' && document.addEventListener) {
            document.addEventListener('keydown', onMeshKeyDown, true);
        }
        if (typeof window !== 'undefined' && window.addEventListener) {
            window.addEventListener('resize', onMeshWindowResize);
        }

        var meshMountedOnce = false;
        var meshInFlight = false;
        var meshDestroyed = false;
        var styleObserver = null;
        var mountObserver = null;
        var treeResizeObserver = null;
        var meshPollTimer = 0;

        function handleVisibilityChange() {
            if (meshDestroyed) return;
            syncFullscreenPortal();
            syncBodyScrollLock();
            if (pane.style.display === 'none') {
                cancelSettleRafs();
                if (mesh3dCtrl && typeof mesh3dCtrl.setActive === 'function') mesh3dCtrl.setActive(false);
            } else {
                applyViewModeLayout(false);
            }
        }

        function cleanupMeshRuntime() {
            if (meshDestroyed) return;
            meshDestroyed = true;
            cancelSettleRafs();
            if (meshPollTimer) {
                clearInterval(meshPollTimer);
                meshPollTimer = 0;
            }
            if (styleObserver) {
                try { styleObserver.disconnect(); } catch (e) {}
                styleObserver = null;
            }
            if (mountObserver) {
                try { mountObserver.disconnect(); } catch (e) {}
                mountObserver = null;
            }
            if (treeResizeObserver) {
                try { treeResizeObserver.disconnect(); } catch (e) {}
                treeResizeObserver = null;
            }
            if (typeof document !== 'undefined' && document.removeEventListener) {
                document.removeEventListener('keydown', onMeshKeyDown, true);
            }
            if (typeof window !== 'undefined' && window.removeEventListener) {
                window.removeEventListener('resize', onMeshWindowResize);
            }
            isMeshFullscreen = false;
            syncFullscreenPortal();
            syncBodyScrollLock();
            if (mesh3dCtrl && typeof mesh3dCtrl.destroy === 'function') mesh3dCtrl.destroy();
        }

        function ensureObservers() {
            if (meshDestroyed || typeof MutationObserver !== 'function') return;
            if (!styleObserver) {
                try {
                    styleObserver = new MutationObserver(handleVisibilityChange);
                    styleObserver.observe(pane, { attributes: true, attributeFilter: ['style'] });
                } catch (e) {}
            }
            if (!mountObserver && typeof document !== 'undefined' && document.body) {
                try {
                    mountObserver = new MutationObserver(function() {
                        if (meshMountedOnce && !document.body.contains(pane)) {
                            cleanupMeshRuntime();
                        }
                    });
                    mountObserver.observe(document.body, { childList: true, subtree: true });
                } catch (e) {}
            }
            if (!treeResizeObserver && typeof ResizeObserver !== 'undefined') {
                try {
                    treeResizeObserver = new ResizeObserver(function() {
                        if (meshDestroyed || pane.style.display === 'none' || viewMode !== '2d') return;
                        var cw = Number(treeStage.clientWidth || 0);
                        var vh = (typeof window !== 'undefined' && Number(window.innerHeight || 0)) || 0;
                        if (Math.abs(cw - lastStageW) >= 2 || Math.abs(vh - lastWinH) >= 2) {
                            lastStageW = cw;
                            lastWinH = vh;
                            scheduleFit2dTree();
                        }
                    });
                    treeResizeObserver.observe(treeStage);
                } catch (e) {}
            }
        }

        ensureObservers();

        meshPollTimer = setInterval(function() {
            var inDom = document.body.contains(pane);
            if (inDom) {
                meshMountedOnce = true;
                ensureObservers();
                syncBodyScrollLock();
                if (!document.hidden && pane.style.display !== 'none' && !meshInFlight) {
                    meshInFlight = true;
                    Promise.resolve(refreshMesh()).then(function() { meshInFlight = false; }, function() { meshInFlight = false; });
                }
            } else if (meshMountedOnce) {
                cleanupMeshRuntime();
            }
        }, 5000);

        pane._onShow = function(opts) {
            if (document.body.contains(pane)) meshMountedOnce = true;
            ensureObservers();
            setMeshFullscreen(!(opts && opts.inlineDefault));
            applyViewModeLayout(true);
            refreshVitalsOnDemand(true);
            return refreshMesh();
        };
        return pane;
    }
});
