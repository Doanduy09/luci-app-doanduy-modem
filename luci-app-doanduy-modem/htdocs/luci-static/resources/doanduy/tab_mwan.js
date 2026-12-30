// DOANDUY Auto Multi-WAN & Bandwidth Aggregation Tab (v2.9.0 - Strict TextNode XSS-Safe)
'use strict';
'require baseclass';
'require rpc';
'require ui';
'require doanduy.pw_hub as pwHub';

var callMwanStatus    = rpc.declare({ object: 'doanduy.mwan', method: 'status', expect: {} });
var callMwanToggle    = rpc.declare({ object: 'doanduy.mwan', method: 'toggle', params: ['enabled'], expect: {} });
var callMwanSetMode   = rpc.declare({ object: 'doanduy.mwan', method: 'setConfig', params: ['mode'], expect: {} });
var callMwanSetWMode  = rpc.declare({ object: 'doanduy.mwan', method: 'setConfig', params: ['weight_mode'], expect: {} });
var callMwanSetWeights = rpc.declare({ object: 'doanduy.mwan', method: 'setConfig', params: ['weight_mode', 'weights'], expect: {} });
var callMwanSetConfig = rpc.declare({ object: 'doanduy.mwan', method: 'setConfig', params: ['mode', 'weight_mode', 'allow_wg_wans', 'ipv6_mode', 'mss_clamp', 'auto_lan_shift', 'game_wan', 'bank_wan', 'banking_hold_sec', 'game_hosts', 'banking_hosts', 'weights', 'allow_mesh_donor_wans'], expect: {} });
var callMwanScanWifi  = rpc.declare({ object: 'doanduy.mwan', method: 'scanWifi', expect: {} });
var callMwanSetWifi   = rpc.declare({ object: 'doanduy.mwan', method: 'setWifiUplink', params: ['action', 'device', 'ssid', 'key', 'encryption', 'bssid', 'channel'], expect: {} });
var callMwanFixSubnet = rpc.declare({ object: 'doanduy.mwan', method: 'fixSubnet', params: ['new_lan_ip'], expect: {} });
var callMwanConfirmSubnet = rpc.declare({ object: 'doanduy.mwan', method: 'confirmSubnet', expect: {} });
var callMwanRollbackSubnet = rpc.declare({ object: 'doanduy.mwan', method: 'rollbackSubnet', expect: {} });
var callAccessList    = rpc.declare({ object: 'doanduy.mwan', method: 'accessList', expect: {} });
var callAccessSet     = rpc.declare({ object: 'doanduy.mwan', method: 'accessSet', params: ['mac', 'name', 'mode', 'sched_start', 'sched_end', 'pin_wan'], expect: {} });
var callMwanDiagBundle = rpc.declare({ object: 'doanduy.mwan', method: 'diagBundle', expect: {} });
var callMwanNetMatrix  = rpc.declare({ object: 'doanduy.mwan', method: 'netMatrix', expect: {} });
var callMwanBenchWans  = rpc.declare({ object: 'doanduy.mwan', method: 'benchmarkWans', expect: {} });
var callMwanSetUsage   = rpc.declare({ object: 'doanduy.mwan', method: 'setUsageLimit', params: ['iface', 'daily_limit_gb', 'monthly_limit_gb', 'billing_day'], expect: {} });
var callMwanResetUsage = rpc.declare({ object: 'doanduy.mwan', method: 'resetUsage', params: ['iface', 'scope'], expect: {} });
var callWakeDevice     = rpc.declare({ object: 'doanduy.mwan', method: 'wakeDevice', params: ['mac'], expect: {} });
var callSetWwanCake    = rpc.declare({ object: 'doanduy.mwan', method: 'setWwanCake', params: ['enable', 'up_mbps'], expect: {} });
var callAdStatus       = rpc.declare({ object: 'doanduy.adshield', method: 'status', expect: {} });
var callAdToggle       = rpc.declare({ object: 'doanduy.adshield', method: 'toggle', params: ['action'], expect: {} });
var callAdFamily       = rpc.declare({ object: 'doanduy.adshield', method: 'family', params: ['action'], expect: {} });
var callAdCleanDns     = rpc.declare({ object: 'doanduy.adshield', method: 'cleanDns', params: ['action'], expect: {} });
var callAdUpdate       = rpc.declare({ object: 'doanduy.adshield', method: 'update', expect: {} });
var callAdAllow        = rpc.declare({ object: 'doanduy.adshield', method: 'addAllow', params: ['domain'], expect: {} });
var callAdBlock        = rpc.declare({ object: 'doanduy.adshield', method: 'addBlock', params: ['domain'], expect: {} });
var callOptStatus      = rpc.declare({ object: 'doanduy.opt', method: 'status', expect: {} });
var callOptApply       = rpc.declare({ object: 'doanduy.opt', method: 'apply', expect: {} });
var callOptReset       = rpc.declare({ object: 'doanduy.opt', method: 'reset', expect: {} });

function svgEl(tag, attrs) {
    var el = document.createElementNS('http://www.w3.org/2000/svg', tag);
    if (attrs) {
        Object.keys(attrs).forEach(function(k) { el.setAttribute(k, String(attrs[k])); });
    }
    return el;
}

function wanKindBadge(kind) {
    switch (String(kind || 'ethernet')) {
        case '5g_modem':   return '📶 5G/LTE';
        case 'wifi_sta':   return '📡 Wi-Fi/Mesh';
        case 'usb_tether': return '📱 USB';
        case 'pppoe':      return '🌐 PPPoE';
        case 'wireguard':  return '🔒 VPN';
        case 'mesh_donor': return '🚀 Mesh Donor';
        default:           return '🔌 Cáp/LAN';
    }
}

function weightSourceLabel(src) {
    var s = String(src || '');
    var tag = (s.indexOf('damped') !== -1) ? ' (đang nghẽn)' : (s.indexOf('high_rtt') !== -1 ? ' (giảm do ping cao)' : '');
    if (s.indexOf('benchmark') === 0) return 'Đo thực tế' + tag;
    if (s.indexOf('passive_peak') === 0) return 'Tự học lưu lượng' + tag;
    if (s === 'manual') return 'Thủ công';
    return 'Cấu hình cổng' + tag;
}

function ensureMwanFlowStyle() {
    if (document.getElementById('dd-mwan-flow-css')) return;
    var st = document.createElement('style');
    st.id = 'dd-mwan-flow-css';
    st.textContent = '@keyframes ddMwanFlow{from{stroke-dashoffset:28}to{stroke-dashoffset:0}}.dd-pipe-anim{animation:ddMwanFlow 1.15s linear infinite}';
    (document.head || document.documentElement).appendChild(st);
}

function txt(s) {
    return document.createTextNode(String(s == null ? '' : s));
}

function setText(el, s) {
    el.textContent = String(s == null ? '' : s);
}

function clearEl(el) {
    while (el.firstChild) el.removeChild(el.firstChild);
}

function notifyRpc(res, fallbackOk) {
    var ok = !!(res && res.success);
    var msg = (res && res.message) ? String(res.message) : (ok ? fallbackOk : 'Thao tác thất bại!');
    ui.addNotification(null, E('p', {}, [ txt(msg) ]), ok ? 'info' : 'danger');
    return ok;
}

function fmtMbps(bytesDelta, secDelta) {
    if (!secDelta || secDelta <= 0 || bytesDelta < 0) return '0.0';
    return ((bytesDelta * 8) / (secDelta * 1000000)).toFixed(1);
}

function fmtBytes(b) {
    var n = parseFloat(b || 0);
    if (n >= 1073741824) return (n / 1073741824).toFixed(2) + ' GB';
    if (n >= 1048576) return (n / 1048576).toFixed(1) + ' MB';
    if (n >= 1024) return (n / 1024).toFixed(0) + ' KB';
    return n.toFixed(0) + ' B';
}

return baseclass.extend({
    renderPane: function() {
        var pollTimer = null;
        var polling = false;
        var pollSeq = 0;
        var lowPingPending = false;
        var lowPingTarget = '';
        var lastStats = {};
        var lastSampleMs = null;
        var lastRateSourceKey = '';
        var lastKnownTotal = { rx: null, tx: null };
        var currentWeights = {};
        var currentData = null;
        var scannedAps = [];

        var pane = E('div', { id: 'pane-mwan', style: 'display: none;' });

        var headerStatus = E('span', { style: 'font-size: 12.5px; font-weight: 700; padding: 4px 12px; border-radius: 999px; background: #e2e8f0; color: #334155;' }, [ txt('Đang tải...') ]);
        var lanAddrBadge = E('a', {
            href: '#',
            style: 'display: none; margin-left: 8px; font-size: 12px; font-weight: 800; padding: 4px 11px; border-radius: 999px; background: #eff6ff; color: #1d4ed8; border: 1px solid #bfdbfe; text-decoration: none;'
        }, [ txt('') ]);
        var netMatrixBtn = E('button', {
            class: 'btn',
            style: 'padding: 10px 14px; font-weight: 750; font-size: 13px; border-radius: 10px; border: 1.5px solid #0284c7; cursor: pointer; background: #f0f9ff; color: #0369a1;',
            click: function() {
                netMatrixBtn.disabled = true;
                setText(netMatrixBtn, '⏳ Đang đo (<2s)...');
                callMwanNetMatrix().then(function(res) {
                    netMatrixBtn.disabled = false;
                    setText(netMatrixBtn, '🩺 Ping & DNS');
                    var rows = [];
                    var fmtMs = function(v) { return (v == null || v === '') ? '❌ Timeout' : (String(v) + ' ms'); };
                    var colMs = function(v) { return (v == null || v === '') ? '#dc2626' : (Number(v) < 45 ? '#059669' : (Number(v) < 100 ? '#d97706' : '#dc2626')); };
                    (Array.isArray(res && res.wans) ? res.wans : []).forEach(function(w) {
                        var p1Txt = w.via_proxy ? ('Proxy 204: ' + fmtMs(w.ping_1111_ms)) : (w.ping_1111_ms != null ? ('1.1.1.1: ' + fmtMs(w.ping_1111_ms)) : (w.https_ms != null ? ('HTTPS: ' + fmtMs(w.https_ms) + ' (ICMP chặn)') : '1.1.1.1: ❌ Timeout'));
                        var p1Col = colMs(w.ping_1111_ms != null ? w.ping_1111_ms : w.https_ms);
                        var p2Txt = w.via_proxy ? (w.ok ? '✅ Tunnel OK' : '❌ Tunnel Lỗi') : ('8.8.8.8: ' + fmtMs(w.ping_8888_ms));
                        var p2Col = w.via_proxy ? (w.ok ? '#059669' : '#dc2626') : colMs(w.ping_8888_ms);
                        rows.push(E('tr', {}, [
                            E('td', { style: 'padding: 6px 10px; font-weight: 700;' }, [ txt('WAN: ' + w.iface + ' (' + w.dev + ')') ]),
                            E('td', { style: 'padding: 6px 10px; font-weight: 700; color: ' + p1Col + ';' }, [ txt(p1Txt) ]),
                            E('td', { style: 'padding: 6px 10px; font-weight: 700; color: ' + p2Col + ';' }, [ txt(p2Txt) ])
                        ]));
                    });
                    (Array.isArray(res && res.dns) ? res.dns : []).forEach(function(d) {
                        rows.push(E('tr', {}, [
                            E('td', { style: 'padding: 6px 10px; font-weight: 700;' }, [ txt('DNS: ' + d.label + ' (' + d.server + ')') ]),
                            E('td', { colspan: '2', style: 'padding: 6px 10px; font-weight: 700; color: ' + colMs(d.ms) + ';' }, [ txt(d.ok ? ('✅ Phân giải google.com: ' + fmtMs(d.ms)) : '❌ DNS Timeout') ])
                        ]));
                    });
                    ui.showModal(_('🩺 Ma Trận Độ Trễ WAN & DNS (' + String((res && res.elapsed_ms) || 0) + ' ms)'), [
                        E('table', { class: 'table', style: 'width: 100%; border-collapse: collapse; font-size: 13px;' }, rows),
                        E('div', { class: 'right', style: 'margin-top: 12px;' }, [ E('button', { class: 'btn cbi-button-action', click: ui.hideModal }, [ txt('Đóng') ]) ])
                    ]);
                }).catch(function() {
                    netMatrixBtn.disabled = false;
                    setText(netMatrixBtn, '🩺 Ping & DNS');
                });
            }
        }, [ txt('🩺 Ping & DNS') ]);

        var benchBtn = E('button', {
            class: 'btn',
            style: 'padding: 10px 14px; font-weight: 750; font-size: 13px; border-radius: 10px; border: 1.5px solid #059669; cursor: pointer; background: #ecfdf5; color: #047857;',
            click: function() {
                benchBtn.disabled = true;
                setText(benchBtn, '⏳ Đang đo tốc độ (~3s)...');
                callMwanBenchWans().then(function(res) {
                    benchBtn.disabled = false;
                    setText(benchBtn, '📊 Đo & Chia Tỷ Lệ');
                    var rows = [];
                    (Array.isArray(res && res.results) ? res.results : []).forEach(function(r) {
                        rows.push(E('tr', {}, [
                            E('td', { style: 'padding: 6px 10px; font-weight: 700;' }, [ txt(String(r.iface || '') + ' (' + String(r.dev || '') + ')') ]),
                            E('td', { style: 'padding: 6px 10px; font-weight: 800; color: ' + (r.ok ? '#059669' : '#dc2626') + ';' }, [ txt(r.ok ? ('⚡ ' + String(r.mbps) + ' Mbps') : '❌ Không đo được') ])
                        ]));
                    });
                    ui.showModal(_('📊 Kết Quả Đo Tốc Độ & Tự Chia Tỷ Lệ (' + String((res && res.elapsed_ms) || 0) + ' ms)'), [
                        E('div', { style: 'font-size: 12.5px; color: #334155; margin-bottom: 10px;' }, [ txt((res && res.message) || 'Hoàn tất đo tốc độ từng WAN.') ]),
                        E('table', { class: 'table', style: 'width: 100%; border-collapse: collapse; font-size: 13px;' }, rows),
                        E('div', { class: 'right', style: 'margin-top: 12px;' }, [ E('button', { class: 'btn cbi-button-action', click: function() { ui.hideModal(); setTimeout(refreshStatus, 1000); } }, [ txt('Đóng') ]) ])
                    ]);
                }).catch(function() {
                    benchBtn.disabled = false;
                    setText(benchBtn, '📊 Đo & Chia Tỷ Lệ');
                });
            }
        }, [ txt('📊 Đo & Chia Tỷ Lệ') ]);

        var toggleBtn = E('button', {
            class: 'btn',
            style: 'padding: 10px 22px; font-weight: 800; font-size: 14px; border-radius: 10px; border: none; cursor: pointer; background: #2563eb; color: #ffffff;'
        }, [ txt('⚡ Bật Gộp Băng Thông') ]);

        var aggStateBanner = E('div', { style: 'display: none; margin-bottom: 14px; padding: 12px 16px; border-radius: 12px; font-size: 13px; font-weight: 700;' });
        var collisionBanner = E('div', { style: 'display: none; margin-bottom: 16px; padding: 14px 16px; border-radius: 12px; background: #fef2f2; border: 1.5px solid #ef4444; color: #991b1b;' });
        var redirectBanner = E('div', { style: 'display: none; margin-bottom: 14px; padding: 12px 16px; border-radius: 12px; background: #dcfce7; border: 2px solid #059669; color: #064e3b; font-size: 13px; font-weight: 700;' });
        var shiftInfoBanner = E('div', { style: 'display: none; margin-bottom: 14px; padding: 11px 15px; border-radius: 12px; background: #ecfdf5; border: 1.5px solid #10b981; color: #065f46; font-size: 12.5px; font-weight: 700;' });
        var safeModeBanner = E('div', { style: 'display: none; margin-bottom: 14px; padding: 12px 16px; border-radius: 12px; background: #fffbeb; border: 2px solid #d97706; color: #78350f; font-size: 12.5px;' });
        var linkWarnBanner = E('div', { style: 'display: none; margin-bottom: 14px; padding: 11px 15px; border-radius: 12px; background: #fffbeb; border: 1.5px solid #f59e0b; color: #92400e; font-size: 12.5px; font-weight: 700;' });
        var redirectTargetUrl = '';

        function showLanRedirect(newIp, redirectUrl) {
            if (!redirectUrl || !/^http:\/\/[0-9.]+\//.test(redirectUrl)) return;
            redirectBanner.style.display = 'block';
            clearEl(redirectBanner);
            redirectBanner.appendChild(E('div', {}, [
                txt('🛡️ Router đã tự đổi IP LAN sang ' + newIp + ' để tránh trùng Router nguồn. Tự chuyển trang sau 8 giây (nếu dùng PC/điện thoại hãy kết nối lại mạng của Router này):')
            ]));
            redirectBanner.appendChild(E('a', {
                href: redirectUrl,
                style: 'display: inline-block; margin-top: 8px; padding: 7px 14px; border-radius: 8px; background: #059669; color: #fff; text-decoration: none; font-weight: 800;'
            }, [ txt('👉 Mở ngay ' + redirectUrl) ]));
            if (redirectTargetUrl !== redirectUrl) {
                redirectTargetUrl = redirectUrl;
                setTimeout(function() { window.location.href = redirectUrl; }, 8000);
            }
        }
        var modeBar = E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(210px, 1fr)); gap: 10px; margin-bottom: 14px;' });
        var prioWanBar = E('div', { style: 'background: #ffffff; border: 1.5px solid #99f6e4; border-radius: 14px; padding: 11px 14px; margin-bottom: 14px;' });
        var flowDiagramCard = E('div', { style: 'background: linear-gradient(135deg, #f8fafc 0%, #ffffff 100%); border: 1.5px solid #cbd5e1; border-radius: 14px; padding: 14px 16px; margin-bottom: 16px;' });
        var summaryRow = E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(175px, 1fr)); gap: 12px; margin-bottom: 18px;' });
        var wanGrid = E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(290px, 1fr)); gap: 14px; margin-bottom: 18px;' });
        var wifiCard = E('div', { style: 'background: #ffffff; border: 1.5px solid #e2e8f0; border-radius: 14px; padding: 16px; margin-bottom: 18px;' });
        var accessCard = E('div', { style: 'background: #ffffff; border: 1.5px solid #e2e8f0; border-radius: 14px; padding: 16px; margin-bottom: 18px;' });
        var accessListWrap = E('div', { style: 'margin-top: 12px;' }, [ txt('Bấm "Quét Thiết Bị" để quản lý chặn mạng / lịch giờ ngủ / ghim WAN từng máy...') ]);
        var knownWanIfaces = [];
        var lastAccessRes = null;
        var advWrap = E('details', { style: 'background: #ffffff; border: 1.5px solid #e2e8f0; border-radius: 14px; padding: 14px 16px; margin-bottom: 18px;' });
        var logPre = E('pre', { style: 'background: #0f172a; color: #cbd5e1; padding: 12px; border-radius: 10px; font-size: 11.5px; max-height: 220px; overflow: auto; white-space: pre-wrap; margin: 8px 0 0;' }, [ txt('Đang đọc log...') ]);

        var advBody = E('div', { style: 'margin-top: 14px; display: grid; grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); gap: 12px;' });
        var selWeightMode = E('select', { class: 'cbi-input-select', style: 'width: 100%;' }, [
            E('option', { value: 'auto' }, [ txt('Tự động theo tốc độ WAN (Khuyên dùng — 1+1=N)') ]),
            E('option', { value: 'manual' }, [ txt('Thủ công (Chọn trọng số x1..x20 từng WAN)') ])
        ]);
        var selAllowWg = E('select', { class: 'cbi-input-select', style: 'width: 100%;' }, [
            E('option', { value: '0' }, [ txt('Tắt — Chỉ gộp WAN vật lý / 5G / Wi-Fi / USB (Mặc định)') ]),
            E('option', { value: '1' }, [ txt('Bật — Cho phép gộp thêm đường hầm WireGuard (Tự chống lặp)') ])
        ]);
        var selAllowDonor = E('select', { class: 'cbi-input-select', style: 'width: 100%;' }, [
            E('option', { value: '1' }, [ txt('Bật — Tự động gộp WAN từ Router Phụ góp mạng (Dual-Master)') ]),
            E('option', { value: '0' }, [ txt('Tắt — Chỉ dùng WAN gắn trực tiếp trên Router Chính') ])
        ]);
        var selIpv6 = E('select', { class: 'cbi-input-select', style: 'width: 100%;' }, [
            E('option', { value: 'block_leak' }, [ txt('Chặn rò rỉ IPv6 (Khuyên dùng cho Banking/Multi-WAN)') ]),
            E('option', { value: 'passthrough' }, [ txt('Cho phép IPv6 đi qua (Passthrough)') ])
        ]);
        var selMss = E('select', { class: 'cbi-input-select', style: 'width: 100%;' }, [
            E('option', { value: '1' }, [ txt('Bật MSS Clamping (Chuẩn PPPoE + 5G)') ]),
            E('option', { value: '0' }, [ txt('Tắt MSS Clamping') ])
        ]);
        var selAutoShift = E('select', { class: 'cbi-input-select', style: 'width: 100%;' }, [
            E('option', { value: '1' }, [ txt('Bật — Tự đổi LAN sang 192.168.2.1 -> .x.1 nếu trùng WAN') ]),
            E('option', { value: '0' }, [ txt('Tắt — Chỉ cảnh báo & hiện nút 1-Click') ])
        ]);
        var inpGameWan = E('select', { class: 'cbi-input-select', style: 'width: 100%;' }, [
            E('option', { value: '' }, [ txt('🤖 Tự động (WAN không PassWall Ping thấp nhất)') ])
        ]);
        var inpBankWan = E('select', { class: 'cbi-input-select', style: 'width: 100%;' }, [
            E('option', { value: '' }, [ txt('🤖 Tự động (WAN không PassWall Ping thấp nhất)') ])
        ]);
        var quickPingSel = E('select', { class: 'cbi-input-select', style: 'width: 100%; font-size: 12px; font-weight: 750; margin-top: 4px; padding: 3px 6px;' }, [
            E('option', { value: '' }, [ txt('🤖 Tự động (Ping thấp nhất)') ])
        ]);
        function syncWanPickSelects(sel, wans, curVal) {
            var list = Array.isArray(wans) ? wans : [];
            var sig = list.map(function(w) { return String(w.iface || '') + ':' + String(w.rtt_ms || ''); }).join(',');
            if (sel.dataset && sel.dataset.wsig === sig) {
                if (document.activeElement !== sel && curVal !== undefined) sel.value = curVal || '';
                return;
            }
            if (sel.dataset) sel.dataset.wsig = sig;
            var keep = (curVal !== undefined) ? (curVal || '') : (sel.value || '');
            clearEl(sel);
            sel.appendChild(E('option', { value: '' }, [ txt('🤖 Tự động (Ping thấp không PassWall)') ]));
            var seen = {};
            list.forEach(function(w) {
                if (!w.iface || seen[w.iface]) return;
                seen[w.iface] = true;
                var lbl = w.iface + ' (' + (w.dev || '') + (w.rtt_ms && w.rtt_ms !== '999' ? (' • ' + w.rtt_ms + 'ms') : '') + ')';
                sel.appendChild(E('option', { value: w.iface }, [ txt(lbl) ]));
            });
            if (keep && !seen[keep]) sel.appendChild(E('option', { value: keep }, [ txt(keep) ]));
            sel.value = keep || '';
        }
        function validMasterIp(ip) {
            var s = String(ip || '');
            var p = s.split('.');
            if (p.length !== 4) return '192.168.1.1';
            for (var i = 0; i < 4; i++) {
                if (!/^\d{1,3}$/.test(p[i])) return '192.168.1.1';
                var n = parseInt(p[i], 10);
                if (n < 0 || n > 255) return '192.168.1.1';
            }
            return s;
        }
        function isCurClusterReadOnly() {
            return !!(currentData && currentData.system && currentData.system.mesh_svc_mode === 'l2_node' && !(currentData.enabled && currentData.status && currentData.status.running));
        }
        function applyLowPingWan(ifaceName) {
            if (isCurClusterReadOnly()) return;
            var cfg0 = (currentData && currentData.config) ? currentData.config : {};
            var mode = cfg0.mode || 'balance';
            var tgt = String(ifaceName || '');
            lowPingPending = true;
            lowPingTarget = tgt;
            pollSeq += 1;
            var mySeq = pollSeq;
            inpGameWan.value = tgt;
            inpBankWan.value = tgt;
            quickPingSel.disabled = true;
            var oldBtns = prioWanBar.querySelectorAll('button');
            for (var bi = 0; bi < oldBtns.length; bi++) oldBtns[bi].disabled = true;
            var hdrStatus = prioWanBar.querySelector('[data-prio-status="1"]');
            if (hdrStatus) setText(hdrStatus, '⏳ Đang lưu ưu tiên: ' + (tgt || 'Tự động (Ping thấp nhất)') + '...');
            callMwanSetConfig(
                mode,
                advHydrated ? selWeightMode.value : (cfg0.weight_mode || 'auto'),
                advHydrated ? selAllowWg.value : (cfg0.allow_wg_wans ? '1' : '0'),
                advHydrated ? selIpv6.value : (cfg0.ipv6_mode || 'block_leak'),
                advHydrated ? selMss.value : (cfg0.mss_clamp === false ? '0' : '1'),
                advHydrated ? selAutoShift.value : (cfg0.auto_lan_shift === false ? '0' : '1'),
                tgt,
                tgt,
                String((advHydrated ? inpHoldSec.value : (cfg0.banking_hold_sec != null ? cfg0.banking_hold_sec : 20)) || '20'),
                advHydrated ? inpGameHosts.value.trim() : String(cfg0.game_hosts || '').trim(),
                advHydrated ? inpBankHosts.value.trim() : String(cfg0.banking_hosts || '').trim(),
                buildWeightsStr(),
                advHydrated ? selAllowDonor.value : (cfg0.allow_mesh_donor_wans === false ? '0' : '1')
            ).then(function(res) {
                if (mySeq !== pollSeq) return;
                lowPingPending = false;
                quickPingSel.disabled = isCurClusterReadOnly();
                if (notifyRpc(res, tgt ? ('Đã đặt ' + tgt + ' làm đường ưu tiên Ping thấp!') : 'Đã chuyển về Tự động chọn WAN Ping thấp nhất!')) {
                    if (currentData && currentData.config) {
                        currentData.config.game_wan = tgt;
                        currentData.config.bank_wan = tgt;
                    }
                }
                refreshStatus();
            }).catch(function(e) {
                if (mySeq !== pollSeq) return;
                lowPingPending = false;
                quickPingSel.disabled = isCurClusterReadOnly();
                ui.addNotification(null, E('p', {}, [ txt('Lỗi đổi WAN ưu tiên Ping: ' + (e && e.message || e)) ]), 'danger');
                refreshStatus();
            });
        }
        quickPingSel.addEventListener('change', function() { applyLowPingWan(quickPingSel.value); });
        var inpHoldSec = E('input', { type: 'number', min: '0', max: '300', class: 'cbi-input-text', style: 'width: 100%;', value: '20' });
        var inpGameHosts = E('input', { type: 'text', class: 'cbi-input-text', style: 'width: 100%;', placeholder: 'VD: 192.168.2.50 192.168.2.51' });
        var inpBankHosts = E('input', { type: 'text', class: 'cbi-input-text', style: 'width: 100%;', placeholder: 'VD: 192.168.2.60 (Ghim cứng 1 IP)' });

        function fieldBox(label, ctrl) {
            return E('div', {}, [
                E('label', { style: 'display: block; font-size: 12px; font-weight: 700; color: #475569; margin-bottom: 5px;' }, [ txt(label) ]),
                ctrl
            ]);
        }

        advBody.appendChild(fieldBox('Chế độ chia trọng số giữa các WAN', selWeightMode));
        advBody.appendChild(fieldBox('Gộp thêm đường hầm VPN WireGuard', selAllowWg));
        advBody.appendChild(fieldBox('Gộp WAN từ Node Mesh phụ góp mạng (Dual-Master)', selAllowDonor));
        advBody.appendChild(fieldBox('Bảo vệ rò rỉ IPv6 (Dual-Stack)', selIpv6));
        advBody.appendChild(fieldBox('Cân bằng MTU/MSS (PPPoE + 5G)', selMss));
        advBody.appendChild(fieldBox('Tự tránh trùng IP LAN với Router nguồn', selAutoShift));
        advBody.appendChild(fieldBox('WAN ưu tiên Gaming (tên interface)', inpGameWan));
        advBody.appendChild(fieldBox('WAN ưu tiên Ngân hàng (tên interface)', inpBankWan));
        advBody.appendChild(fieldBox('Thời gian giữ ổn định Banking sau hồi phục (giây)', inpHoldSec));
        advBody.appendChild(fieldBox('IP máy chơi Game (Ghim WAN ping thấp)', inpGameHosts));
        advBody.appendChild(fieldBox('IP máy Ngân hàng / Làm việc (Ghim 1 IP tuyệt đối)', inpBankHosts));

        var saveAdvBtn = E('button', {
            class: 'btn cbi-button-save',
            style: 'margin-top: 14px; padding: 9px 20px; font-weight: 700; border-radius: 8px; background: #0f766e; color: #fff; border: none; cursor: pointer;'
        }, [ txt('💾 Lưu Cấu Hình & Trọng Số') ]);

        var copyDiagBtn = E('button', {
            class: 'btn cbi-button-action',
            style: 'padding: 7px 14px; font-weight: 700; border-radius: 8px; margin-top: 14px; margin-left: 8px;',
            click: function() {
                copyDiagBtn.disabled = true;
                setText(copyDiagBtn, '⏳ Đang xuất bệnh án...');
                callMwanDiagBundle().then(function(res) {
                    copyDiagBtn.disabled = false;
                    setText(copyDiagBtn, '📋 Sao Chép Bệnh Án Cho Thợ');
                    var payload = (res && res.bundle_text) ? String(res.bundle_text) : JSON.stringify(res || {});
                    if (navigator.clipboard && navigator.clipboard.writeText) {
                        navigator.clipboard.writeText(payload).then(function() {
                            ui.addNotification(null, E('p', {}, [ txt('Đã sao chép bệnh án Multi-WAN (đã lọc bỏ toàn bộ mật khẩu Wi-Fi / token) vào bộ nhớ tạm!') ]), 'info');
                        }).catch(function() {
                            ui.showModal(_('Bệnh án Multi-WAN (Copy thủ công)'), [ E('textarea', { readonly: true, style: 'width: 100%; height: 220px; font-family: monospace; font-size: 11px;' }, [ txt(payload) ]), E('div', { class: 'right' }, [ E('button', { class: 'btn', click: ui.hideModal }, [ txt('Đóng') ]) ]) ]);
                        });
                    } else {
                        ui.showModal(_('Bệnh án Multi-WAN (Copy thủ công)'), [ E('textarea', { readonly: true, style: 'width: 100%; height: 220px; font-family: monospace; font-size: 11px;' }, [ txt(payload) ]), E('div', { class: 'right' }, [ E('button', { class: 'btn', click: ui.hideModal }, [ txt('Đóng') ]) ]) ]);
                    }
                }).catch(function() {
                    copyDiagBtn.disabled = false;
                    setText(copyDiagBtn, '📋 Sao Chép Bệnh Án Cho Thợ');
                });
            }
        }, [ txt('📋 Sao Chép Bệnh Án Cho Thợ') ]);

        var healthCheckBtn = E('button', {
            class: 'btn cbi-button-action',
            style: 'padding: 7px 14px; font-weight: 700; border-radius: 8px; margin-top: 14px; margin-left: 8px; background: #ecfdf5; color: #065f46; border: 1px solid #6ee7b7;',
            click: function() {
                healthCheckBtn.disabled = true;
                setText(healthCheckBtn, '⏳ Đang kiểm tra...');
                callMwanDiagBundle().then(function(res) {
                    healthCheckBtn.disabled = false;
                    setText(healthCheckBtn, '🩺 Tự Kiểm Tra 4 Trục');
                    var h = (res && res.health) ? res.health : {};
                    var p = h.pillars || {};
                    function badge(state, label) {
                        var icon = (state === 'ok') ? '🟢' : ((state === 'warn') ? '🟠' : ((state === 'off') ? '⚪' : '🟡'));
                        return E('div', { style: 'padding: 7px 10px; border-radius: 8px; background: #f8fafc; border: 1px solid #e2e8f0; font-size: 12px;' }, [ txt(icon + ' ' + label) ]);
                    }
                    var rows = [
                        badge(h.overlay_state || 'unknown', '/overlay (Flash): ' + (h.overlay_pct != null ? (h.overlay_pct + '%') : 'Chưa rõ')),
                        badge(h.tmp_state || 'unknown', '/tmp (RAM): ' + (h.tmp_pct != null ? (h.tmp_pct + '%') : 'Chưa rõ')),
                        badge(h.conntrack_state || 'unknown', 'Conntrack: ' + (h.conntrack_pct != null ? (h.conntrack_count + '/' + h.conntrack_max + ' (' + h.conntrack_pct + '%)') : 'Chưa rõ')),
                        badge(h.clock_ok ? 'ok' : 'warn', 'Đồng hồ NTP: ' + (h.clock_ok ? 'Đã đồng bộ' : 'Chưa đồng bộ (< 2024)')),
                        badge((p.modem && p.modem.state) || 'unknown', 'Modem 5G: ' + ((p.modem && p.modem.detail) || 'Chưa rõ')),
                        badge((p.mwan && p.mwan.state) || 'unknown', 'Multi-WAN: ' + ((p.mwan && p.mwan.detail) || 'Chưa rõ')),
                        badge((p.mesh && p.mesh.state) || 'unknown', 'Auto-Mesh: ' + ((p.mesh && p.mesh.detail) || 'Chưa rõ')),
                        badge((p.proxy && p.proxy.state) || 'unknown', 'Proxy Hub: ' + ((p.proxy && p.proxy.detail) || 'Chưa rõ'))
                    ];
                    ui.showModal(_('🩺 Kiểm Tra Sức Khỏe Hệ Thống (Chỉ đọc)'), [
                        E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(210px, 1fr)); gap: 8px; margin-bottom: 12px;' }, rows),
                        E('div', { class: 'right' }, [ E('button', { class: 'btn', click: ui.hideModal }, [ txt('Đóng') ]) ])
                    ]);
                }).catch(function() {
                    healthCheckBtn.disabled = false;
                    setText(healthCheckBtn, '🩺 Tự Kiểm Tra 4 Trục');
                });
            }
        }, [ txt('🩺 Tự Kiểm Tra 4 Trục') ]);

        advWrap.appendChild(E('summary', { style: 'font-weight: 800; font-size: 14px; color: #1e293b; cursor: pointer;' }, [ txt('⚙️ Cấu Hình Nâng Cao (IPv6 Guard, Gaming Pin, Banking Pin & Nhật Ký)') ]));
        advWrap.appendChild(advBody);
        advWrap.appendChild(E('div', { style: 'display: flex; flex-wrap: wrap; align-items: center;' }, [ saveAdvBtn, copyDiagBtn, healthCheckBtn ]));
        advWrap.appendChild(E('div', { style: 'margin-top: 14px; font-size: 12.5px; font-weight: 700; color: #475569;' }, [ txt('📜 Nhật ký hoạt động trực tiếp (/var/run/doanduy_mwan/mwan.log):') ]));
        advWrap.appendChild(logPre);

        var wifiStatusText = E('div', { style: 'font-size: 13px; color: #475569; margin-bottom: 10px;' }, [ txt('Chưa ghép sóng Wi-Fi/Mesh phụ.') ]);
        var wifiActiveList = E('div', { style: 'display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 10px;' });
        var wifiScanBtn = E('button', { class: 'btn', style: 'padding: 7px 14px; border-radius: 8px; border: 1.5px solid #2563eb; background: #eff6ff; color: #1d4ed8; font-weight: 700; cursor: pointer;' }, [ txt('📡 Quét Sóng Wi-Fi / Mesh') ]);
        var wifiDiscBtn = E('button', { class: 'btn', style: 'display: none; padding: 7px 14px; border-radius: 8px; border: 1.5px solid #dc2626; background: #fef2f2; color: #b91c1c; font-weight: 700; cursor: pointer; margin-left: 8px;' }, [ txt('✖ Ngắt Tất Cả Sóng Phụ') ]);
        var wifiApSelect = E('select', { class: 'cbi-input-select', style: 'min-width: 240px;' }, [
            E('option', { value: '' }, [ txt('-- Bấm Quét Sóng để chọn Wi-Fi/Mesh --') ])
        ]);
        var wifiPassInp = E('input', { type: 'password', class: 'cbi-input-text', placeholder: 'Mật khẩu Wi-Fi (bỏ trống nếu mở)', style: 'min-width: 200px;' });
        var wifiConnBtn = E('button', { class: 'btn', style: 'padding: 8px 16px; border-radius: 8px; border: none; background: #0284c7; color: #fff; font-weight: 700; cursor: pointer;' }, [ txt('🔗 Ghép Vào Gộp Băng Thông') ]);

        wifiCard.appendChild(E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px; margin-bottom: 10px;' }, [
            E('div', { style: 'font-weight: 800; font-size: 14.5px; color: #0f172a;' }, [ txt('📶 Gộp Thêm Sóng Wi-Fi / Mesh (Hỗ trợ đa băng tần 2–14 nguồn mạng)') ]),
            E('div', {}, [wifiScanBtn, wifiDiscBtn])
        ]));
        wifiCard.appendChild(wifiStatusText);
        wifiCard.appendChild(wifiActiveList);
        wifiCard.appendChild(E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap; align-items: center;' }, [wifiApSelect, wifiPassInp, wifiConnBtn]));

        function buildWeightsStr() {
            var arr = [];
            Object.keys(currentWeights).forEach(function(k) {
                arr.push(k + '=' + currentWeights[k]);
            });
            return arr.join(',');
        }

        function saveModeOnly(newMode) {
            ui.showModal(_('Đang chuyển chế độ'), [ E('p', { class: 'spinning' }, [ txt('Đang cập nhật chế độ định tuyến...') ]) ]);
            callMwanSetMode(newMode).then(function(res) {
                ui.hideModal();
                if (notifyRpc(res, 'Đã chuyển chế độ thành công!')) {
                    setTimeout(refreshStatus, 1500);
                }
            }).catch(function(e) {
                ui.hideModal();
                ui.addNotification(null, E('p', {}, [ txt('Lỗi chuyển chế độ: ' + (e && e.message || e)) ]), 'danger');
            });
        }

        function saveAllConfig() {
            var mode = (currentData && currentData.config) ? currentData.config.mode : 'balance';
            pollSeq++;
            ui.showModal(_('Đang áp dụng'), [ E('p', { class: 'spinning' }, [ txt('Đang cập nhật chính sách Multi-WAN không gián đoạn...') ]) ]);
            callMwanSetConfig(
                mode,
                selWeightMode.value,
                selAllowWg.value,
                selIpv6.value,
                selMss.value,
                selAutoShift.value,
                inpGameWan.value.trim(),
                inpBankWan.value.trim(),
                String(inpHoldSec.value || '20'),
                inpGameHosts.value.trim(),
                inpBankHosts.value.trim(),
                buildWeightsStr(),
                selAllowDonor.value
            ).then(function(res) {
                ui.hideModal();
                if (notifyRpc(res, 'Đã lưu cấu hình thành công!')) {
                    setTimeout(refreshStatus, 1500);
                }
            }).catch(function(e) {
                ui.hideModal();
                ui.addNotification(null, E('p', {}, [ txt('Lỗi lưu cấu hình: ' + (e && e.message || e)) ]), 'danger');
            });
        }

        saveAdvBtn.addEventListener('click', saveAllConfig);

        toggleBtn.addEventListener('click', function() {
            if (isCurClusterReadOnly()) {
                var mIp = validMasterIp(currentData && currentData.system && currentData.system.mesh_master_ip);
                window.open('http://' + mIp + '/cgi-bin/luci/admin/modem/control', '_blank', 'noopener,noreferrer');
                return;
            }
            var nextEn = !(currentData && currentData.enabled);
            toggleBtn.disabled = true;
            ui.showModal(nextEn ? _('Đang tự động thiết lập Gộp Băng Thông A–Z') : _('Đang tắt Gộp Băng Thông'), [
                E('p', { class: 'spinning' }, [ txt(nextEn
                    ? 'Đang tự dò toàn bộ cổng WAN / SIM 5G / Wi-Fi, kiểm tra chống trùng IP LAN, cấu hình tường lửa & nftables...'
                    : 'Đang gỡ bảng định tuyến Multi-WAN và khôi phục trạng thái hệ thống...') ])
            ]);
            callMwanToggle(nextEn ? '1' : '0').then(function(res) {
                ui.hideModal();
                toggleBtn.disabled = false;
                if (notifyRpc(res, 'Đã cập nhật trạng thái Multi-WAN!')) {
                    if (res && res.lan_shifted && res.redirect_url) {
                        showLanRedirect(res.new_lan_ip || '', res.redirect_url);
                    } else {
                        setTimeout(refreshStatus, 2000);
                    }
                }
            }).catch(function(e) {
                ui.hideModal();
                toggleBtn.disabled = false;
                ui.addNotification(null, E('p', {}, [ txt('Lỗi bật/tắt: ' + (e && e.message || e)) ]), 'danger');
            });
        });

        wifiScanBtn.addEventListener('click', function() {
            wifiScanBtn.disabled = true;
            setText(wifiScanBtn, '⏳ Đang quét...');
            callMwanScanWifi().then(function(res) {
                wifiScanBtn.disabled = false;
                setText(wifiScanBtn, '📡 Quét Sóng Wi-Fi / Mesh');
                clearEl(wifiApSelect);
                if (!res || !res.success) {
                    notifyRpc(res, '');
                    wifiApSelect.appendChild(E('option', { value: '' }, [ txt('Quét sóng thất bại') ]));
                    return;
                }
                scannedAps = Array.isArray(res.aps) ? res.aps : [];
                if (!scannedAps.length) {
                    wifiApSelect.appendChild(E('option', { value: '' }, [ txt('Không tìm thấy mạng Wi-Fi nào') ]));
                    return;
                }
                scannedAps.forEach(function(ap, idx) {
                    var peerTag = ap.is_doanduy_peer ? '⭐ [DoanDuy/Mesh] ' : '';
                    var label = peerTag + '[' + String(ap.band || '?').toUpperCase() + ' CH' + String(ap.channel || 0) + ' • ' + String(ap.encryption_label || ap.encryption || '') + '] ' + String(ap.ssid || '') + ' (' + String(ap.signal || -99) + ' dBm)';
                    wifiApSelect.appendChild(E('option', { value: String(idx) }, [ txt(label) ]));
                });
            }).catch(function(e) {
                wifiScanBtn.disabled = false;
                setText(wifiScanBtn, '📡 Quét Sóng Wi-Fi / Mesh');
                ui.addNotification(null, E('p', {}, [ txt('Lỗi quét Wi-Fi: ' + (e && e.message || e)) ]), 'danger');
            });
        });

        wifiConnBtn.addEventListener('click', function() {
            var idx = parseInt(wifiApSelect.value, 10);
            if (isNaN(idx) || !scannedAps[idx]) {
                ui.addNotification(null, E('p', {}, [ txt('Vui lòng bấm Quét Sóng và chọn 1 mạng Wi-Fi/Mesh trước!') ]), 'warning');
                return;
            }
            var ap = scannedAps[idx];
            wifiConnBtn.disabled = true;
            callMwanSetWifi('connect', ap.device, ap.ssid, wifiPassInp.value, ap.encryption || 'psk2', ap.bssid || '', String(ap.channel || '')).then(function(res) {
                wifiConnBtn.disabled = false;
                if (notifyRpc(res, 'Đang kết nối Wi-Fi Uplink...')) {
                    if (!(currentData && currentData.enabled)) {
                        callMwanToggle('1').then(function(tr) {
                            notifyRpc(tr, 'Đã tự động BẬT Gộp Băng Thông với sóng Wi-Fi/Mesh vừa ghép!');
                            if (tr && tr.lan_shifted && tr.redirect_url) {
                                showLanRedirect(tr.new_lan_ip || '', tr.redirect_url);
                            } else {
                                setTimeout(refreshStatus, 4000);
                            }
                        }).catch(function() { setTimeout(refreshStatus, 5000); });
                    } else {
                        setTimeout(refreshStatus, 5000);
                    }
                }
            }).catch(function(e) {
                wifiConnBtn.disabled = false;
                ui.addNotification(null, E('p', {}, [ txt('Lỗi ghép Wi-Fi: ' + (e && e.message || e)) ]), 'danger');
            });
        });

        wifiDiscBtn.addEventListener('click', function() {
            wifiDiscBtn.disabled = true;
            callMwanSetWifi('disconnect', '', '', '', '', '', '').then(function(res) {
                wifiDiscBtn.disabled = false;
                if (notifyRpc(res, 'Đã ngắt Wi-Fi Uplink!')) {
                    setTimeout(refreshStatus, 3000);
                }
            }).catch(function(e) {
                wifiDiscBtn.disabled = false;
                ui.addNotification(null, E('p', {}, [ txt('Lỗi ngắt Wi-Fi: ' + (e && e.message || e)) ]), 'danger');
            });
        });

        function schedulerLabel(s) {
            if (s === 'numgen') return 'Chia vòng luồng';
            if (s === 'jhash') return 'Băm luồng chuẩn';
            if (s === 'failover') return 'Dự phòng';
            if (s === 'sticky') return 'Cố định thiết bị';
            return 'Cân bằng luồng';
        }

        function fmtRateTxt(v) {
            return (v === null || v === undefined || isNaN(v)) ? '—' : v.toFixed(1);
        }

        function renderFlowDiagram(en, st, cfg, wanRows, totRx, totTx, aggState, pinnedClients, isClusterView) {
            ensureMwanFlowStyle();
            clearEl(flowDiagramCard);
            var isRun = !!(en && st.running);
            var showSoloGhost = isRun && aggState === 'solo';
            var pipeItems = wanRows.slice();
            if (showSoloGhost) {
                pipeItems.push({ isGhost: true });
            }
            var nItems = Math.max(1, pipeItems.length);
            var rowH = 56;
            var svgH = Math.max(112, nItems * rowH);
            var hubY = Math.round(svgH / 2);

            var titleLeft = isRun
                ? (aggState === 'aggregating'
                    ? ('🌊 Sơ Đồ Luồng Gộp Trực Tiếp (' + String(st.bal_wans || 0) + ' Đường Mạng Đang Cộng Dồn)')
                    : (aggState === 'solo'
                        ? '⚠️ Sơ Đồ Luồng Trực Tiếp (Đang Chạy Đơn 1 WAN — Chờ Nguồn Thứ 2 Để Gộp)'
                        : (aggState === 'failover' ? '🛡️ Sơ Đồ Dự Phòng Trực Tiếp (1 WAN Chính + Dự Phòng)' : '🔴 Sơ Đồ Luồng Trực Tiếp (Tất Cả WAN Đang Mất Mạng)')))
                : '🔌 Sơ Đồ Các Nguồn Mạng Đã Phát Hiện (Sẵn Sàng Bật Gộp A–Z)';
            var wModePill = E('button', {
                class: 'btn',
                disabled: isClusterView ? true : null,
                style: 'padding: 3px 10px; font-size: 11.5px; font-weight: 750; border-radius: 999px; border: 1px solid #94a3b8; background: #ffffff; color: #334155; cursor: ' + (isClusterView ? 'default' : 'pointer') + ';',
                click: function() {
                    if (isClusterView) return;
                    var nextWm = (cfg.weight_mode === 'manual') ? 'auto' : 'manual';
                    callMwanSetWMode(nextWm).then(function(r) {
                        if (notifyRpc(r, 'Đã đổi chế độ chia trọng số!')) setTimeout(refreshStatus, 1000);
                    }).catch(function() {});
                }
            }, [ txt(isClusterView ? ('⚖️ Trọng số cụm: ' + (cfg.weight_mode === 'manual' ? 'Thủ công' : 'Tự động theo tốc độ')) : (cfg.weight_mode === 'manual' ? '⚖️ Trọng số: Thủ công (bấm để Tự động)' : '⚖️ Trọng số: Tự động theo tốc độ (bấm đổi Thủ công)')) ]);

            flowDiagramCard.appendChild(E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px; margin-bottom: 10px;' }, [
                E('div', { style: 'font-size: 13.5px; font-weight: 850; color: #0f172a;' }, [ txt(titleLeft) ]),
                wModePill
            ]));

            if (!pipeItems.length) {
                flowDiagramCard.appendChild(E('div', { style: 'padding: 14px; font-size: 12.5px; color: #64748b; background: #f8fafc; border-radius: 10px; border: 1px dashed #cbd5e1;' }, [
                    txt('Chưa phát hiện nguồn Internet nào. Hãy cắm dây WAN, SIM 5G, USB 4G/5G hoặc ghép sóng Wi-Fi/Mesh phía dưới.')
                ]));
                return;
            }

            var leftCol = E('div', { style: 'display: flex; flex-direction: column; gap: 8px; min-width: 220px; flex: 1.15;' });
            var svgWrap = E('div', { style: 'flex: 0.9; min-width: 120px; display: flex; align-items: center;' });
            var svg = svgEl('svg', { viewBox: '0 0 180 ' + svgH, width: '100%', height: svgH, preserveAspectRatio: 'none', style: 'display: block; overflow: visible;' });

            pipeItems.forEach(function(item, i) {
                var cy = Math.round((i + 0.5) * (svgH / nItems));
                if (item.isGhost) {
                    leftCol.appendChild(E('div', {
                        style: 'min-height: 46px; padding: 7px 10px; border-radius: 10px; border: 1.5px dashed #94a3b8; background: #f8fafc; color: #64748b; display: flex; flex-direction: column; justify-content: center;'
                    }, [
                        E('div', { style: 'font-weight: 800; font-size: 12px;' }, [ txt('➕ Chờ WAN #2 (Chưa có nguồn gộp thêm)') ]),
                        E('div', { style: 'font-size: 11px;' }, [ txt('Cắm dây WAN / USB 5G / Ghép Wi-Fi bên dưới — tự gộp A–Z') ])
                    ]));
                    svg.appendChild(svgEl('path', {
                        d: 'M 0 ' + cy + ' C 70 ' + cy + ', 110 ' + hubY + ', 180 ' + hubY,
                        fill: 'none', stroke: '#94a3b8', 'stroke-width': '2.5', 'stroke-dasharray': '6 6'
                    }));
                    return;
                }
                var w = item.w;
                var role = String(w.role || (w.state === 'READY' ? 'ready' : 'down'));
                var activeFlow = (role === 'aggregating' || role === 'solo' || role === 'active_primary');
                var pipeCol = role === 'aggregating' ? '#10b981' : (role === 'solo' ? '#f59e0b' : (role === 'active_primary' || role === 'ready' ? '#3b82f6' : (role === 'standby_dup_ip' || role === 'standby_failover' ? '#94a3b8' : '#ef4444')));
                var sharePct = Number(w.target_share_pct || 0);
                var livePct = (totRx !== null && totRx > 0.2 && activeFlow && item.rxMbps !== null) ? Math.round((item.rxMbps / totRx) * 100) : sharePct;
                var strokeW = activeFlow ? Math.max(3, Math.min(12, Math.round(3 + (sharePct / 100) * 9))) : 2.5;

                leftCol.appendChild(E('div', {
                    style: 'min-height: 46px; padding: 7px 10px; border-radius: 10px; border: 1.5px solid ' + pipeCol + '; background: #ffffff; display: flex; justify-content: space-between; align-items: center; gap: 8px;'
                }, [
                    E('div', { style: 'min-width: 0;' }, [
                        E('div', { style: 'font-weight: 800; font-size: 12px; color: #0f172a; white-space: nowrap; overflow: hidden; text-overflow: ellipsis;' }, [
                            txt(wanKindBadge(w.wan_kind) + ' • ' + w.iface + (w._isThisNode ? ' ⭐ [Máy này]' : ''))
                        ]),
                        E('div', { style: 'font-size: 11px; color: #475569;' }, [
                            txt('⬇️' + fmtRateTxt(item.rxMbps) + ' / ⬆️' + fmtRateTxt(item.txMbps) + ' Mbps' + (w.cap_mbps ? (' • Ước tính ' + w.cap_mbps + 'M') : ''))
                        ])
                    ]),
                    E('div', { style: 'text-align: right; flex-shrink: 0;' }, [
                        E('div', { style: 'font-weight: 850; font-size: 12.5px; color: ' + pipeCol + ';' }, [ txt(activeFlow ? (sharePct + '%') : (role === 'ready' ? 'Sẵn sàng' : 'Chờ')) ]),
                        E('div', { style: 'font-size: 10px; color: #64748b;' }, [ txt(activeFlow && totRx !== null && totRx > 0.2 ? ('Thực: ' + livePct + '%') : (w.dev || '')) ])
                    ])
                ]));

                var dPath = 'M 0 ' + cy + ' C 70 ' + cy + ', 110 ' + hubY + ', 180 ' + hubY;
                svg.appendChild(svgEl('path', {
                    d: dPath, fill: 'none', stroke: pipeCol, 'stroke-width': strokeW, 'stroke-opacity': activeFlow ? '0.28' : '0.45',
                    'stroke-dasharray': activeFlow ? '' : '5 5', 'stroke-linecap': 'round'
                }));
                if (activeFlow) {
                    var animP = svgEl('path', {
                        d: dPath, fill: 'none', stroke: pipeCol, 'stroke-width': Math.max(2, strokeW - 2),
                        'stroke-dasharray': '10 18', 'stroke-linecap': 'round'
                    });
                    animP.setAttribute('class', 'dd-pipe-anim');
                    svg.appendChild(animP);
                }
                svg.appendChild(svgEl('circle', { cx: '4', cy: cy, r: '4', fill: pipeCol }));
            });
            svg.appendChild(svgEl('circle', { cx: '176', cy: hubY, r: '7', fill: aggState === 'aggregating' ? '#10b981' : (aggState === 'solo' ? '#f59e0b' : '#2563eb') }));
            svgWrap.appendChild(svg);

            var hubCol = aggState === 'aggregating' ? '#059669' : (aggState === 'solo' ? '#d97706' : (aggState === 'failover' ? '#2563eb' : '#475569'));
            var hubBg  = aggState === 'aggregating' ? '#ecfdf5' : (aggState === 'solo' ? '#fffbeb' : (aggState === 'failover' ? '#eff6ff' : '#f8fafc'));
            var hubTitle = !isRun ? '⚪ CHƯA BẬT GỘP' : (aggState === 'aggregating' ? ('🚀 ĐANG GỘP ' + (st.bal_wans || 0) + ' WAN') : (aggState === 'solo' ? '⚠️ CHẠY ĐƠN 1 WAN' : (aggState === 'failover' ? '🛡️ DỰ PHÒNG' : '🔴 MẤT MẠNG')));
            var upCountVal = (typeof st.up_wans === 'number') ? st.up_wans : wanRows.length;
            var rightHub = E('div', {
                style: 'min-width: 190px; flex: 0.9; align-self: center; padding: 14px 16px; border-radius: 14px; border: 2px solid ' + hubCol + '; background: ' + hubBg + '; text-align: center;'
            }, [
                E('div', { style: 'font-size: 11.5px; font-weight: 850; color: ' + hubCol + '; letter-spacing: 0.3px;' }, [ txt(hubTitle) ]),
                E('div', { style: 'font-size: 20px; font-weight: 900; color: #0f172a; margin-top: 6px;' }, [ txt('⬇️ ' + fmtRateTxt(totRx) + ' Mbps') ]),
                E('div', { style: 'font-size: 12.5px; font-weight: 750; color: #6d28d9; margin-top: 2px;' }, [ txt('⬆️ ' + fmtRateTxt(totTx) + ' Mbps') ]),
                E('div', { style: 'font-size: 11px; color: #475569; margin-top: 6px;' }, [ txt('Tổng nguồn: ' + String(upCountVal) + ' WAN sống • ' + schedulerLabel(st.scheduler || cfg.mode)) ])
            ]);

            flowDiagramCard.appendChild(E('div', { style: 'display: flex; align-items: stretch; gap: 6px; flex-wrap: wrap;' }, [ leftCol, svgWrap, rightHub ]));
            if (Array.isArray(pinnedClients) && pinnedClients.length > 0) {
                var pDesc = pinnedClients.map(function(p) { return String(p.count) + ' máy → ' + String(p.wan); }).join(', ');
                flowDiagramCard.appendChild(E('div', {
                    style: 'margin-top: 8px; padding: 6px 10px; border-radius: 8px; background: #fffbeb; border: 1px solid #fcd34d; color: #92400e; font-size: 11.5px; font-weight: 700;'
                }, [ txt('📌 Đang ghim WAN riêng (' + pDesc + '): kết nối mới từ thiết bị bị ghim sẽ đi ưu tiên 1 WAN đó (không gộp 2 WAN). Chỉnh tại mục Kiểm Soát Thiết Bị bên dưới.') ]));
            }
        }

        var advHydrated = false;
        function renderData(res) {
            if (!res || !res.success) return;
            currentData = res;
            var en = !!res.enabled;
            var st = res.status || {};
            var cfg = res.config || {};
            var sys = res.system || {};
            var cm = res.cluster_mwan || null;
            var isClusterView = (sys.mesh_svc_mode === 'l2_node' && !(en && st.running) && cm && cm.running && Array.isArray(cm.wans) && cm.wans.length > 0);
            var myDonorSlot = Number(sys.donor_slot_id || 0);
            if (isClusterView) {
                en = true;
                st = cm;
                cfg = Object.assign({}, cfg, { mode: cm.mode || cfg.mode || 'sticky', weight_mode: cm.weight_mode || cfg.weight_mode || 'auto' });
            }
            var wans = Array.isArray(st.wans) && st.wans.length ? st.wans : (Array.isArray(res.preview_wans) ? res.preview_wans : []);
            if (isClusterView && myDonorSlot > 0) {
                wans = wans.map(function(w) {
                    return Object.assign({}, w, { _isThisNode: (Number(w.donor_slot || 0) === myDonorSlot) });
                });
            }
            var isPreview = !(en && st.running) && !(Array.isArray(st.wans) && st.wans.length) && wans.length > 0;
            var rateSourceKey = isClusterView
                ? ('cluster:' + String(cm.master_ip || '') + ':' + String(cm.instance_id || ''))
                : ('local:' + String(st.instance_id || ''));
            if (rateSourceKey !== lastRateSourceKey) {
                lastStats = {};
                lastSampleMs = null;
                lastKnownTotal = { rx: null, tx: null };
                lastRateSourceKey = rateSourceKey;
            }
            var rawSampleMs = isClusterView ? cm.sample_ms : res.sample_ms;
            var hasSrvMs = (typeof rawSampleMs === 'number' && isFinite(rawSampleMs) && rawSampleMs >= 0);
            var curSampleMs = hasSrvMs ? rawSampleMs : null;
            var elapsedMs = (curSampleMs !== null && lastSampleMs !== null) ? (curSampleMs - lastSampleMs) : null;
            var shortBurst = (curSampleMs !== null && elapsedMs !== null && elapsedMs >= 0 && elapsedMs < 500);
            var acceptTick = (curSampleMs !== null) && !shortBurst;
            if (curSampleMs === null || (elapsedMs !== null && elapsedMs < 0)) {
                lastStats = {};
                lastSampleMs = null;
                lastKnownTotal = { rx: null, tx: null };
                elapsedMs = null;
            }

            var aggState = st.agg_state || ((en && st.running)
                ? ((st.up_wans || 0) === 0 ? 'down' : (cfg.mode === 'failover' ? 'failover' : ((st.bal_wans || 0) >= 2 ? 'aggregating' : 'solo')))
                : 'stopped');

            var phaseTxt = (st.setup_phase === 'shifting_lan_ip') ? ' • Đang đổi IP LAN chống trùng...' : ((st.setup_phase === 'discovering_wans' || st.setup_phase === 'preparing_firewall_offload') ? ' • Đang tự cấu hình...' : '');
            if (isClusterView) {
                var cMip = validMasterIp(sys.mesh_master_ip);
                var staleTxt = cm.stale ? (' • ⚠️ Đồng bộ cũ ' + String(cm.age_sec || 0) + 's') : '';
                setText(headerStatus, sys.donor_verified_wan
                    ? ('🟢 CỤM MESH ĐANG GỘP ' + (st.bal_wans || st.up_wans || 0) + ' WAN (Chính ' + cMip + (myDonorSlot > 0 ? (' • Máy này góp Donor #' + myDonorSlot) : ' • Máy này đang góp WAN') + ')' + staleTxt)
                    : ('🟢 CỤM MESH ĐANG GỘP ' + (st.bal_wans || st.up_wans || 0) + ' WAN (Nhận mạng từ Chính ' + cMip + ')' + staleTxt));
                headerStatus.style.background = '#dcfce7'; headerStatus.style.color = '#166534';
                aggStateBanner.style.display = 'block';
                aggStateBanner.style.background = '#ecfdf5'; aggStateBanner.style.border = '1.5px solid #10b981'; aggStateBanner.style.color = '#065f46';
                clearEl(aggStateBanner);
                aggStateBanner.appendChild(E('span', {}, [
                    txt('🚀 ' + (sys.donor_verified_wan
                        ? ('Router Phụ này ĐANG TỰ ĐỘNG GÓP 5G/WAN (Slot Donor #' + (myDonorSlot || '?') + ') vào bộ Gộp Băng Thông tổng ' + (st.bal_wans || st.up_wans || 0) + ' đường mạng trên Router Chính (' + cMip + ')! ')
                        : ('Router Phụ Mesh L2 đang sử dụng chung bộ Gộp Băng Thông tổng ' + (st.bal_wans || st.up_wans || 0) + ' đường mạng từ Router Chính (' + cMip + '). ')))
                ]));
                aggStateBanner.appendChild(E('a', {
                    href: 'http://' + cMip + '/cgi-bin/luci/admin/modem/control',
                    target: '_blank',
                    rel: 'noopener noreferrer',
                    style: 'font-weight: 800; color: #047857; text-decoration: underline;'
                }, [ txt('Mở Điều Khiển Trên Router Chính →') ]));
            } else if (en && st.running) {
                if (aggState === 'aggregating') {
                    setText(headerStatus, '🟢 ĐANG GỘP ' + (st.bal_wans || 0) + ' ĐƯỜNG MẠNG (v' + (st.version || '2.9.0') + ' • ' + (st.up_wans || 0) + ' WAN Sống)' + phaseTxt);
                    headerStatus.style.background = '#dcfce7'; headerStatus.style.color = '#166534';
                    aggStateBanner.style.display = 'none';
                } else if (aggState === 'solo') {
                    setText(headerStatus, '⚠️ CHẾ ĐỘ ĐƠN MẠNG • 1 WAN Sống (chờ WAN #2 để gộp)' + phaseTxt);
                    headerStatus.style.background = '#fef3c7'; headerStatus.style.color = '#92400e';
                    aggStateBanner.style.display = 'block';
                    aggStateBanner.style.background = '#fffbeb'; aggStateBanner.style.border = '1.5px solid #f59e0b'; aggStateBanner.style.color = '#92400e';
                    setText(aggStateBanner, '⚠️ Hiện chỉ có 1 nguồn Internet đang hoạt động nên hệ thống đang chạy ĐƠN MẠNG (100% qua 1 WAN). Hãy cắm thêm dây cáp quang, USB 5G/4G hoặc bấm "Quét Sóng Wi-Fi / Mesh" bên dưới — Router sẽ tự động gộp 2–14 nguồn từ A–Z ngay khi có nguồn thứ 2!');
                } else if (aggState === 'failover') {
                    setText(headerStatus, '🛡️ CHẾ ĐỘ DỰ PHÒNG • 1 WAN Chính / ' + (st.up_wans || 0) + ' WAN Sống' + phaseTxt);
                    headerStatus.style.background = '#dbeafe'; headerStatus.style.color = '#1e40af';
                    aggStateBanner.style.display = 'none';
                } else {
                    setText(headerStatus, '🔴 MẤT MẠNG TẤT CẢ WAN (v' + (st.version || '2.9.0') + ')' + phaseTxt);
                    headerStatus.style.background = '#fee2e2'; headerStatus.style.color = '#991b1b';
                    aggStateBanner.style.display = 'none';
                }
            } else if (sys.mesh_svc_mode === 'l2_node') {
                var mIp = validMasterIp(sys.mesh_master_ip);
                setText(headerStatus, sys.donor_verified_wan
                    ? ('🌉 NODE MESH L2 • Đang góp WAN lên Chính (' + mIp + ')')
                    : ('🌉 NODE MESH L2 • Đang nhận mạng từ Chính (' + mIp + ')'));
                headerStatus.style.background = '#e0f2fe'; headerStatus.style.color = '#075985';
                aggStateBanner.style.display = 'block';
                aggStateBanner.style.background = '#f0f9ff'; aggStateBanner.style.border = '1.5px solid #38bdf8'; aggStateBanner.style.color = '#0c4a6e';
                clearEl(aggStateBanner);
                aggStateBanner.appendChild(E('span', {}, [
                    txt('🌉 Thiết bị đang là Router Phụ Auto-Mesh L2 — bộ Gộp Băng Thông tổng chạy tập trung trên Router Chính (' + mIp + '). ' +
                        (sys.donor_verified_wan
                            ? 'WAN/5G trên máy này đã đạt chuẩn Internet (HTTP 204) và đang tự động đẩy lên Router Chính qua tunnel dd_dw.'
                            : 'Nếu cắm thêm WAN/5G có Internet thật (không bị trang nạp cước/captive) vào máy này, hệ thống sẽ tự động góp lên Router Chính.') + ' ')
                ]));
                aggStateBanner.appendChild(E('a', {
                    href: 'http://' + mIp + '/cgi-bin/luci/admin/modem/control',
                    target: '_blank',
                    rel: 'noopener noreferrer',
                    style: 'font-weight: 800; color: #0284c7; text-decoration: underline;'
                }, [ txt('Mở Gộp Băng Thông Router Chính →') ]));
            } else {
                setText(headerStatus, en ? '🟡 Đang khởi động...' : ('⚪ Đang Tắt' + (isPreview ? (' • Phát hiện ' + wans.length + ' WAN sẵn sàng gộp') : ' (An toàn mặc định)')));
                headerStatus.style.background = '#f1f5f9'; headerStatus.style.color = '#475569';
                aggStateBanner.style.display = 'none';
            }

            if (sys.lan_ip && /^\d+\.\d+\.\d+\.\d+$/.test(sys.lan_ip)) {
                lanAddrBadge.style.display = 'inline-block';
                lanAddrBadge.href = 'http://' + sys.lan_ip + '/cgi-bin/luci/admin/modem/control';
                setText(lanAddrBadge, '📍 Địa chỉ Router: http://' + sys.lan_ip);
            } else {
                lanAddrBadge.style.display = 'none';
            }

            if (sys.mesh_svc_mode === 'l2_node' && !(res.enabled && res.status && res.status.running)) {
                var btnMip = validMasterIp(sys.mesh_master_ip);
                setText(toggleBtn, '👑 Quản Lý Tại Chính (' + btnMip + ')');
                toggleBtn.style.background = '#0f766e';
                benchBtn.style.display = 'none';
            } else {
                setText(toggleBtn, en ? '⏹ Tắt Gộp Băng Thông' : '⚡ Bật Gộp Băng Thông');
                toggleBtn.style.background = en ? '#dc2626' : '#2563eb';
                benchBtn.style.display = '';
            }
            advWrap.style.display = isClusterView ? 'none' : '';
            wifiCard.style.display = isClusterView ? 'none' : '';
            accessCard.style.display = isClusterView ? 'none' : '';
            if (passwallCard) passwallCard.style.display = isClusterView ? 'none' : '';

            // Auto-shifted LAN notification banner + polling-driven redirect when shift occurs after Wi-Fi DHCP!
            var curHost = String(window.location.hostname || '');
            if (/^\d+\.\d+\.\d+\.\d+$/.test(curHost) && sys.lan_ip && /^\d+\.\d+\.\d+\.\d+$/.test(sys.lan_ip) && sys.lan_ip !== curHost &&
                (st.setup_phase === 'shifting_lan_ip' || sys.lan_shifted_from === curHost)) {
                showLanRedirect(sys.lan_ip, 'http://' + sys.lan_ip + '/cgi-bin/luci/admin/modem/control');
            }
            if (sys.lan_shifted_from && sys.managed_lan_ip && sys.lan_ip === sys.managed_lan_ip) {
                shiftInfoBanner.style.display = 'block';
                setText(shiftInfoBanner, '🛡️ Multi-WAN đã tự động chuyển dải LAN từ ' + sys.lan_shifted_from + ' → ' + sys.lan_ip + '/24 để tránh trùng IP với Router/Modem nguồn (Auto-Mesh đã được đồng bộ giữ nguyên IP này).');
            } else {
                shiftInfoBanner.style.display = 'none';
            }

            var sm = (res && res.safe_mode) ? res.safe_mode : null;
            if (!isClusterView && sm && sm.active) {
                safeModeBanner.style.display = 'block';
                clearEl(safeModeBanner);
                safeModeBanner.appendChild(E('div', { style: 'font-weight: 800;' }, [
                    txt('⏳ SAFE-MODE ĐỔI IP LAN: ' + (sm.prev_ip || '?') + ' → ' + (sm.new_ip || '?') + ' (còn ' + (sm.remaining_sec || 0) + 's sẽ tự hoàn tác về IP cũ nếu không xác nhận!)')
                ]));
                safeModeBanner.appendChild(E('div', { style: 'margin-top: 8px; display: flex; gap: 8px; flex-wrap: wrap;' }, [
                    E('button', {
                        type: 'button',
                        style: 'padding: 6px 14px; border-radius: 8px; border: none; background: #059669; color: #fff; font-weight: 800; cursor: pointer;',
                        click: function() {
                            callMwanConfirmSubnet().then(function(cr) {
                                notifyRpc(cr, 'Đã xác nhận giữ IP LAN mới!');
                                refreshStatus();
                            }).catch(function(e) {
                                ui.addNotification(null, E('p', {}, [ txt('Lỗi xác nhận Safe-Mode: ' + (e && e.message || e)) ]), 'danger');
                            });
                        }
                    }, [ txt('✅ Xác nhận Giữ IP Mới') ]),
                    E('button', {
                        type: 'button',
                        style: 'padding: 6px 14px; border-radius: 8px; border: none; background: #dc2626; color: #fff; font-weight: 800; cursor: pointer;',
                        click: function() {
                            callMwanRollbackSubnet().then(function(rr) {
                                if (notifyRpc(rr, 'Đang hoàn tác về IP LAN cũ...') && rr && rr.redirect_url) {
                                    setTimeout(function() { window.location.href = rr.redirect_url; }, 4500);
                                }
                            }).catch(function(e) {
                                ui.addNotification(null, E('p', {}, [ txt('Lỗi hoàn tác IP LAN: ' + (e && e.message || e)) ]), 'danger');
                            });
                        }
                    }, [ txt('↩️ Hoàn tác ngay về ' + (sm.prev_ip || 'IP cũ')) ])
                ]));
            } else {
                safeModeBanner.style.display = 'none';
            }

            if (Array.isArray(res.link_warnings) && res.link_warnings.length) {
                linkWarnBanner.style.display = 'block';
                setText(linkWarnBanner, '⚠️ CẢNH BÁO DÂY MẠNG CHẬM: ' + res.link_warnings.map(function(w) { return w.dev + ' (' + w.speed_mbps + ' Mbps)'; }).join(', ') + ' — Hãy kiểm tra lại dây mạng bấm đủ 8 sợi Cat5e/Cat6!');
            } else {
                linkWarnBanner.style.display = 'none';
            }

            // Subnet collision alert (100% TextNode safe, dynamic 192.168.2.1 -> 192.168.x.1 picker!)
            if (st.subnet_collisions && String(st.subnet_collisions).trim() !== '') {
                collisionBanner.style.display = 'block';
                clearEl(collisionBanner);
                var sugIp = (st.suggested_lan_ip && /^\d+\.\d+\.\d+\.\d+$/.test(st.suggested_lan_ip))
                    ? st.suggested_lan_ip
                    : ((sys.suggested_lan_ip && /^\d+\.\d+\.\d+\.\d+$/.test(sys.suggested_lan_ip)) ? sys.suggested_lan_ip : '192.168.2.1');
                var fixBtn = E('button', {
                    class: 'btn',
                    style: 'margin-top: 8px; padding: 7px 14px; border-radius: 8px; border: none; background: #dc2626; color: #fff; font-weight: 700; cursor: pointer;',
                    click: function() {
                        if (!confirm('Đổi IP LAN router sang ' + sugIp + '/24 để tách dải hoàn toàn khỏi router nguồn?')) return;
                        callMwanFixSubnet(sugIp).then(function(r) {
                            if (notifyRpc(r, 'Đã đổi IP LAN sang ' + sugIp + '!')) {
                                var targetUrl = (r && r.redirect_url && /^http:\/\/[0-9.]+\//.test(r.redirect_url)) ? r.redirect_url : ('http://' + sugIp + '/cgi-bin/luci');
                                setTimeout(function() { window.location.href = targetUrl; }, 6000);
                            }
                        }).catch(function(e) {
                            ui.addNotification(null, E('p', {}, [ txt('Lỗi đổi IP LAN: ' + (e && e.message || e)) ]), 'danger');
                        });
                    }
                }, [ txt('🛠️ 1-Click Đổi IP LAN sang ' + sugIp + ' (Tránh trùng WAN)') ]);
                collisionBanner.appendChild(E('div', { style: 'font-weight: 800;' }, [ txt('⚠️ PHÁT HIỆN TRÙNG DẢI IP LAN & WAN: ' + st.subnet_collisions) ]));
                collisionBanner.appendChild(E('div', { style: 'font-size: 12.5px; margin-top: 4px;' }, [ txt('WAN trùng subnet với br-lan (' + (sys.lan_ip || '?') + ') đã tự động bị bỏ qua để tránh mất mạng. Hệ thống đề xuất dải sạch kế tiếp ' + sugIp + '/24:') ]));
                collisionBanner.appendChild(fixBtn);
            } else {
                collisionBanner.style.display = 'none';
            }

            // Mode quick buttons (clean DOANDUY Auto A-Z naming — send ONLY mode!)
            clearEl(modeBar);
            [
                { k: 'sticky',    t: '🔒 Cố Định IP Theo Thiết Bị (Khuyên dùng)', desc: 'Mỗi máy 1 IP vào/ra cố định (không đổi IP), nhiều máy tự gộp N WAN' },
                { k: 'pcc',       t: '🏦 Cân Bằng Thông Minh (Giữ Phiên)',        desc: 'Giữ nguyên IP theo từng máy chủ Web/App/Ngân hàng' },
                { k: 'pcc_ports', t: '🚀 Gộp Đa Luồng Tốc Độ Cao',                 desc: 'Băm theo luồng/cổng, giữ ổn định kết nối & kéo max tốc độ' },
                { k: 'balance',   t: '⚡ Gộp Tốc Độ Tối Đa (1+1=N)',               desc: 'Cộng dồn mọi luồng Speedtest/IDM + tự ghim Ngân hàng & Game' },
                { k: 'failover',  t: '🛡️ Chỉ Dự Phòng (Failover)',                 desc: 'Chạy 1 WAN chính, tự chuyển nhanh khi đứt mạng' }
            ].forEach(function(m) {
                var act = (cfg.mode === m.k);
                modeBar.appendChild(E('button', {
                    type: 'button',
                    disabled: isClusterView ? true : null,
                    title: isClusterView ? 'Quản lý tập trung tại Router Chính' : '',
                    style: 'display: flex; flex-direction: column; justify-content: flex-start; width: 100%; height: auto; min-height: 68px; white-space: normal; line-height: 1.35; box-sizing: border-box; text-align: left; padding: 10px 12px; border-radius: 12px; cursor: ' + (isClusterView ? 'default' : 'pointer') + '; opacity: ' + (isClusterView && !act ? '0.6' : '1') + '; border: 2px solid ' + (act ? '#2563eb' : '#cbd5e1') + '; background: ' + (act ? '#eff6ff' : '#ffffff') + '; color: #0f172a;',
                    click: function() { if (!isClusterView) saveModeOnly(m.k); }
                }, [
                    E('div', { style: 'font-weight: 800; font-size: 13px; line-height: 1.3; color: ' + (act ? '#1d4ed8' : '#0f172a') + ';' }, [ txt(m.t) ]),
                    E('div', { style: 'font-size: 11px; line-height: 1.35; color: #64748b; margin-top: 4px; white-space: normal;' }, [ txt(m.desc) ])
                ]));
            });

            if (!lowPingPending) {
                clearEl(prioWanBar);
                var pwBdev = String(st.pw_bind_dev || '');
                var autoPickW = null;
                wans.forEach(function(w) { if (String(w.id || '') === String(st.game_wan_slot || '')) autoPickW = w; });
                var prioHeaderTxt = cfg.game_wan
                    ? ('Đang ghim thủ công: ' + cfg.game_wan + ' đi trước (Game / Bank / Failover #1)')
                    : ('Mặc định Tự động: Đường không PassWall Ping thấp nhất' + (autoPickW ? (' → đang chọn ' + autoPickW.iface + (autoPickW.rtt_ms && autoPickW.rtt_ms !== '999' ? (' (' + autoPickW.rtt_ms + ' ms)') : '')) : ''));
                var prioBtnRow = E('div', { style: 'display: flex; flex-wrap: wrap; gap: 8px; margin-top: 8px;' });
                var isAutoPrio = !cfg.game_wan;
                prioBtnRow.appendChild(E('button', {
                    type: 'button',
                    class: 'btn',
                    disabled: isClusterView ? true : null,
                    style: 'padding: 6px 12px; border-radius: 999px; font-size: 12px; font-weight: 800; cursor: ' + (isClusterView ? 'default' : 'pointer') + '; border: 2px solid ' + (isAutoPrio ? '#0f766e' : '#cbd5e1') + '; background: ' + (isAutoPrio ? '#f0fdfa' : '#f8fafc') + '; color: ' + (isAutoPrio ? '#0f766e' : '#475569') + ';',
                    click: function() { if (!isClusterView) applyLowPingWan(''); }
                }, [ txt('🤖 Tự động (Không PassWall • Ping thấp nhất)') ]));
                wans.forEach(function(w) {
                    var isThisPin = (String(cfg.game_wan || '') === String(w.iface || '') && String(w.iface || '') !== '');
                    var hasPw = !!(w.tunnel_only || (pwBdev && w.dev === pwBdev));
                    var isPsus = !!(!hasPw && w.proxy_suspected);
                    var pingStr = (w.rtt_ms && w.rtt_ms !== '999' && w.rtt_ms !== '0') ? (w.rtt_ms + 'ms') : 'Chờ';
                    var stateTag = hasPw ? ' • Đang chạy PassWall' : (isPsus ? ' • Qua Proxy/Ping cao' : ' • Sạch');
                    var btnLbl = (isThisPin ? '⭐ ' : ((hasPw || isPsus) ? '🛡️ ' : '⚡ ')) + w.iface + ' (' + pingStr + stateTag + ')';
                    prioBtnRow.appendChild(E('button', {
                        type: 'button',
                        class: 'btn',
                        disabled: isClusterView ? true : null,
                        style: 'padding: 6px 12px; border-radius: 999px; font-size: 12px; font-weight: 800; cursor: ' + (isClusterView ? 'default' : 'pointer') + '; border: 2px solid ' + (isThisPin ? '#2563eb' : ((hasPw || isPsus) ? '#f59e0b' : '#cbd5e1')) + '; background: ' + (isThisPin ? '#eff6ff' : '#ffffff') + '; color: ' + (isThisPin ? '#1d4ed8' : '#0f172a') + ';',
                        click: function() { if (!isClusterView) applyLowPingWan(w.iface); }
                    }, [ txt(btnLbl) ]));
                });
                prioWanBar.appendChild(E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 6px;' }, [
                    E('div', { style: 'font-size: 12.5px; font-weight: 850; color: #0f766e;' }, [ txt('🎯 Chọn Đường Ưu Tiên Đi Trước (Ping Thấp • Không PassWall)') ]),
                    E('div', { 'data-prio-status': '1', style: 'font-size: 11.5px; font-weight: 700; color: #475569;' }, [ txt(prioHeaderTxt) ])
                ]));
                prioWanBar.appendChild(prioBtnRow);
            }

            var totRxSum = 0, totTxSum = 0;
            var totComplete = (wans.length > 0);
            var seenIfaces = {};
            var wanRows = [];
            clearEl(wanGrid);
            wans.forEach(function(w) {
                seenIfaces[w.iface] = true;
                var prev = lastStats[w.iface];
                var hasBytes = (w.rx_bytes !== null && w.rx_bytes !== undefined && w.tx_bytes !== null && w.tx_bytes !== undefined && !isNaN(Number(w.rx_bytes)) && !isNaN(Number(w.tx_bytes)));
                var curRx = hasBytes ? Number(w.rx_bytes) : null;
                var curTx = hasBytes ? Number(w.tx_bytes) : null;
                var curId = String(w.dev || '') + '#' + String(w.ifindex !== undefined ? w.ifindex : '');
                var rxMbps = null, txMbps = null;
                if (shortBurst && prev) {
                    rxMbps = (prev.rxMbps !== undefined) ? prev.rxMbps : null;
                    txMbps = (prev.txMbps !== undefined) ? prev.txMbps : null;
                } else if (acceptTick && hasBytes) {
                    if (prev && elapsedMs !== null && elapsedMs >= 500 && prev.devId === curId && curRx >= prev.rx && curTx >= prev.tx) {
                        rxMbps = ((curRx - prev.rx) * 8) / (elapsedMs * 1000);
                        txMbps = ((curTx - prev.tx) * 8) / (elapsedMs * 1000);
                    }
                    lastStats[w.iface] = { rx: curRx, tx: curTx, devId: curId, rxMbps: rxMbps, txMbps: txMbps };
                } else if (acceptTick) {
                    delete lastStats[w.iface];
                }
                if (rxMbps === null || txMbps === null) {
                    totComplete = false;
                } else {
                    totRxSum += rxMbps;
                    totTxSum += txMbps;
                }
                wanRows.push({ w: w, rxMbps: rxMbps, txMbps: txMbps });
                if (currentWeights[w.iface] === undefined) currentWeights[w.iface] = w.weight || 1;

                var isReady = (w.state === 'READY');
                var isUp = (w.state === 'UP' && w.ubus_up === 1);
                var role = String(w.role || (isReady ? 'ready' : (!isUp ? 'down' : (w.dup_standby === 1 ? 'standby_dup_ip' : (aggState === 'solo' ? 'solo' : 'aggregating')))));
                var sharePct = Number(w.target_share_pct || 0);
                var badgeText = '🔴 MẤT MẠNG';
                var borderCol = '#ef4444';
                var bgBadge = '#fee2e2';
                var colBadge = '#991b1b';
                if (role === 'ready') {
                    badgeText = '🔵 SẴN SÀNG GỘP'; borderCol = '#3b82f6'; bgBadge = '#dbeafe'; colBadge = '#1e40af';
                } else if (role === 'aggregating') {
                    badgeText = '🟢 ĐANG GỘP (' + sharePct + '%)'; borderCol = '#10b981'; bgBadge = '#dcfce7'; colBadge = '#166534';
                } else if (role === 'solo') {
                    badgeText = '🟡 ĐANG CHẠY ĐƠN (100%)'; borderCol = '#f59e0b'; bgBadge = '#fef3c7'; colBadge = '#92400e';
                } else if (role === 'active_primary') {
                    badgeText = '🔵 WAN CHÍNH (100%)'; borderCol = '#2563eb'; bgBadge = '#dbeafe'; colBadge = '#1e40af';
                } else if (role === 'standby_failover') {
                    badgeText = '⚪ DỰ PHÒNG SẴN SÀNG'; borderCol = '#94a3b8'; bgBadge = '#f1f5f9'; colBadge = '#475569';
                } else if (role === 'standby_dup_ip') {
                    badgeText = '🟡 DỰ PHÒNG (TRÙNG IP)'; borderCol = '#f59e0b'; bgBadge = '#fef3c7'; colBadge = '#92400e';
                } else if (role === 'blocked_loop') {
                    badgeText = '⛔ CHẶN VÒNG LẶP MESH'; borderCol = '#dc2626'; bgBadge = '#fee2e2'; colBadge = '#991b1b';
                } else if (w.reason === 'probe_failed' && w.wan_kind === '5g_modem' && w.ubus_up === 1) {
                    badgeText = '🟠 SIM KHÔNG DATA (KT gói / trùng IMEI)'; borderCol = '#f97316'; bgBadge = '#ffedd5'; colBadge = '#9a3412';
                }

                var isAutoWt = (cfg.weight_mode !== 'manual') || isClusterView;
                var wtCtrl;
                if (isAutoWt) {
                    wtCtrl = E('span', { style: 'font-size: 11.5px; font-weight: 800; color: #0f766e; background: #f0fdfa; border: 1px solid #99f6e4; padding: 3px 9px; border-radius: 999px;' }, [
                        txt('Tự động x' + String(w.eff_weight || w.weight || 1) + (w.cap_mbps ? (' • ~' + w.cap_mbps + ' Mbps') : '') + ' (' + weightSourceLabel(w.weight_source) + ')')
                    ]);
                } else {
                    wtCtrl = E('select', {
                        style: 'padding: 3px 6px; border-radius: 6px; border: 1px solid #cbd5e1; font-weight: 700;',
                        change: function(ev) {
                            currentWeights[w.iface] = parseInt(ev.target.value, 10) || 1;
                            callMwanSetWeights('manual', buildWeightsStr()).then(function(r) {
                                notifyRpc(r, 'Đã cập nhật trọng số WAN ' + w.iface + '!');
                            }).catch(function() {});
                        }
                    });
                    for (var wi = 1; wi <= 20; wi++) {
                        var opt = E('option', { value: String(wi) }, [ txt('Trọng số x' + wi) ]);
                        if (wi === currentWeights[w.iface]) opt.selected = true;
                        wtCtrl.appendChild(opt);
                    }
                }

                var u = w.usage || null;
                var usageEl = null;
                if (u) {
                    var dLim = Number(u.daily_limit_gb || 0);
                    var mLim = Number(u.monthly_limit_gb || 0);
                    var bDay = Math.max(1, Math.min(28, Number(u.billing_day || 1)));
                    var pct = 0;
                    if (dLim > 0) pct = Math.max(pct, Math.min(100, (Number(u.daily_bytes || 0) / (dLim * 1073741824)) * 100));
                    if (mLim > 0) pct = Math.max(pct, Math.min(100, (Number(u.monthly_bytes || 0) / (mLim * 1073741824)) * 100));
                    var barCol = (u.warn_level === 'exceeded') ? '#dc2626' : (u.warn_level === 'warn' ? '#d97706' : '#10b981');
                    var qBtn = E('button', {
                        class: 'btn',
                        style: 'padding: 2px 7px; font-size: 11px; border-radius: 6px; border: 1px solid #cbd5e1; background: #f8fafc; cursor: pointer;',
                        click: function() {
                            var inpD = E('input', { type: 'number', step: '0.5', min: '0', value: String(dLim), class: 'cbi-input-text', style: 'width: 90px;' });
                            var inpM = E('input', { type: 'number', step: '1', min: '0', value: String(mLim), class: 'cbi-input-text', style: 'width: 90px;' });
                            var inpB = E('input', { type: 'number', step: '1', min: '1', max: '28', value: String(bDay), class: 'cbi-input-text', style: 'width: 70px;' });
                            ui.showModal(_('📊 Hạn Mức Dung Lượng WAN: ' + w.iface), [
                                E('div', { style: 'font-size: 12px; color: #475569; margin-bottom: 10px;' }, [ txt('Theo dõi riêng theo từng thẻ SIM ICCID' + (u.iccid ? (' (' + u.iccid + ')') : '') + ' & chu kỳ ngày chốt cước (0 = tắt cảnh báo).') ]),
                                E('div', { style: 'display: flex; gap: 12px; flex-wrap: wrap; align-items: center; margin-bottom: 12px;' }, [
                                    E('label', {}, [ txt('Hạn mức Ngày (GB): '), inpD ]),
                                    E('label', {}, [ txt('Hạn mức Tháng (GB): '), inpM ]),
                                    E('label', {}, [ txt('Ngày chốt chu kỳ (1–28): '), inpB ])
                                ]),
                                E('div', { class: 'right', style: 'display: flex; gap: 8px; justify-content: flex-end;' }, [
                                    E('button', { class: 'btn cbi-button-reset', click: function() {
                                        callMwanResetUsage(w.iface, 'all').then(function(r) { ui.hideModal(); notifyRpc(r, 'Đã đặt lại đồng hồ!'); refreshStatus(); });
                                    } }, [ txt('↺ Reset Bộ Đếm') ]),
                                    E('button', { class: 'btn', click: ui.hideModal }, [ txt('Hủy') ]),
                                    E('button', { class: 'btn cbi-button-save', click: function() {
                                        callMwanSetUsage(w.iface, String(inpD.value || '0'), String(inpM.value || '0'), String(inpB.value || '1')).then(function(r) { ui.hideModal(); notifyRpc(r, 'Đã lưu hạn mức!'); refreshStatus(); });
                                    } }, [ txt('💾 Lưu Hạn Mức') ])
                                ])
                            ]);
                        }
                    }, [ txt('⚙️ Hạn mức') ]);
                    var uTxt = '📊 Ngày: ' + fmtBytes(u.daily_bytes) + (dLim > 0 ? (' / ' + dLim + ' GB') : '') + '  •  Chu kỳ (N' + bDay + '): ' + fmtBytes(u.monthly_bytes) + (mLim > 0 ? (' / ' + mLim + ' GB') : '');
                    if (u.iccid) uTxt += '  •  SIM ..' + String(u.iccid).slice(-6);
                    var uChildren = [
                        E('div', { style: 'display: flex; justify-content: space-between; align-items: center; gap: 6px;' }, [
                            E('span', { style: 'font-size: 11.5px; font-weight: 700; color: ' + (u.warn_level === 'none' ? '#475569' : barCol) + ';' }, [ txt(uTxt) ]),
                            isClusterView ? E('span') : qBtn
                        ])
                    ];
                    if (u.est_days_left !== undefined && u.est_days_left !== null) {
                        var burnGb = u.avg_daily_mb ? (u.avg_daily_mb >= 1024 ? (u.avg_daily_mb / 1024).toFixed(2) + ' GB' : u.avg_daily_mb + ' MB') : '';
                        uChildren.push(E('div', { style: 'font-size: 11px; color: #64748b; margin-top: 3px;' }, [
                            txt('⏱️ Dự báo: Còn ~' + String(u.est_days_left) + ' ngày' + (burnGb ? (' (TB 7 ngày: ' + burnGb + '/ngày)') : ''))
                        ]));
                    }
                    if (dLim > 0 || mLim > 0) {
                        uChildren.push(E('div', { style: 'height: 4px; background: #e2e8f0; border-radius: 99px; overflow: hidden; margin-top: 4px;' }, [
                            E('div', { style: 'height: 100%; width: ' + pct.toFixed(1) + '%; background: ' + barCol + ';' })
                        ]));
                    }
                    usageEl = E('div', { style: 'margin-top: 6px; padding-top: 6px; border-top: 1px dotted #e2e8f0;' }, uChildren);
                }

                wanGrid.appendChild(E('div', {
                    style: 'background: #ffffff; border: 2px solid ' + borderCol + '; border-radius: 14px; padding: 14px 16px; box-shadow: 0 4px 14px rgba(15,23,42,0.05);'
                }, [
                    E('div', { style: 'display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px; gap: 6px;' }, [
                        E('div', { style: 'font-weight: 850; font-size: 14.5px; color: #0f172a;' }, [ txt(wanKindBadge(w.wan_kind) + ' • WAN #' + w.id + ' • ' + w.iface + ' (' + w.dev + ')' + (w._isThisNode ? ' ⭐ [Máy này đang góp]' : '') + ((st.pw_bind_dev && w.dev === st.pw_bind_dev) ? ' 🛡️ PassWall' : '')) ]),
                        E('span', { style: 'font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: ' + bgBadge + '; color: ' + colBadge + '; flex-shrink: 0;' }, [ txt(badgeText) ])
                    ]),
                    E('div', { style: 'font-size: 12.5px; color: #334155; line-height: 1.7;' }, [
                        E('div', {}, [ txt((w.tunnel_only && !w.pub_ip ? ('🛡️ Proxy Exit: ' + (w.proxy_exit_ip || 'Chỉ qua Proxy (SIM 0đ)')) : ('🌐 Public IP: ' + (w.pub_ip || 'Đang dò...'))) + '  |  IP/GW: ' + (w.ip || '-') + ' → ' + (w.gw || '-')) ]),
                        E('div', {}, [ txt('⏱ Ping: ' + (w.rtt_ms || '-') + ' ms  |  Sức khỏe: ' + (w.probe_score || 0) + '/3  |  Mark: ' + (w.mark || '-')) ]),
                        E('div', { style: 'font-weight: 700; color: #0369a1; margin-top: 4px;' }, [ txt('⬇️ ' + fmtRateTxt(rxMbps) + ' Mbps  •  ⬆️ ' + fmtRateTxt(txMbps) + ' Mbps  (Dữ liệu: ⬇️' + fmtBytes(w.rx_bytes) + ' / ⬆️' + fmtBytes(w.tx_bytes) + ')') ])
                    ]),
                    usageEl || E('span', {}),
                    E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 6px; margin-top: 10px; padding-top: 8px; border-top: 1px dashed #e2e8f0;' }, [
                        E('span', { style: 'font-size: 11.5px; color: #64748b;' }, [ txt('Tỷ lệ chia luồng (' + sharePct + '%):') ]),
                        E('div', { style: 'display: flex; align-items: center; gap: 6px; flex-wrap: wrap;' }, [
                            (function() {
                                var isLowPrio = (String(cfg.game_wan || '') === String(w.iface || '') && String(w.iface || '') !== '') || (String(cfg.game_wan || '') === '' && String(st.game_wan_slot || '') === String(w.id || ''));
                                var isPinnedThis = (String(cfg.game_wan || '') === String(w.iface || '') && String(w.iface || '') !== '');
                                return E('button', {
                                    type: 'button',
                                    class: 'btn',
                                    disabled: isClusterView ? true : null,
                                    style: 'padding: 2px 8px; font-size: 11px; border-radius: 999px; font-weight: 800; cursor: ' + (isClusterView ? 'default' : 'pointer') + '; border: 1px solid ' + (isPinnedThis ? '#0f766e' : (isLowPrio ? '#14b8a6' : '#cbd5e1')) + '; background: ' + (isPinnedThis ? '#0f766e' : (isLowPrio ? '#f0fdfa' : '#f8fafc')) + '; color: ' + (isPinnedThis ? '#ffffff' : (isLowPrio ? '#0f766e' : '#475569')) + ';',
                                    click: function() { if (!isClusterView) applyLowPingWan(isPinnedThis ? '' : w.iface); }
                                }, [ txt(isPinnedThis ? '⭐ Đang ghim Ping thấp' + (isClusterView ? '' : ' (Bấm bỏ)') : (isLowPrio ? '⚡ Đang ưu tiên Ping thấp' : (isClusterView ? 'WAN Phụ' : '🎯 Chọn làm Ping thấp'))) ]);
                            })(),
                            wtCtrl
                        ])
                    ])
                ]));
            });
            if (acceptTick) {
                Object.keys(lastStats).forEach(function(k) { if (!seenIfaces[k]) delete lastStats[k]; });
                if (curSampleMs !== null) lastSampleMs = curSampleMs;
            }
            var totRxMbps = totComplete ? totRxSum : (shortBurst ? lastKnownTotal.rx : null);
            var totTxMbps = totComplete ? totTxSum : (shortBurst ? lastKnownTotal.tx : null);
            if (totComplete) { lastKnownTotal.rx = totRxSum; lastKnownTotal.tx = totTxSum; }
            else if (acceptTick) { lastKnownTotal.rx = null; lastKnownTotal.tx = null; }

            renderFlowDiagram(en, st, cfg, wanRows, totRxMbps, totTxMbps, aggState, res.pinned_clients, isClusterView);

            if (!wans.length) {
                wanGrid.appendChild(E('div', { style: 'padding: 16px; color: #64748b; background: #f8fafc; border-radius: 12px;' }, [ txt('Chưa phát hiện WAN nào đang hoạt động. Bật Gộp Băng Thông sau khi cắm dây WAN, SIM 5G hoặc ghép sóng Wi-Fi phía dưới.') ]));
            }

            clearEl(summaryRow);
            var prevWansSig = knownWanIfaces.join(',');
            knownWanIfaces = wans.map(function(x) { return x.iface; }).filter(Boolean);
            if (lastAccessRes && knownWanIfaces.join(',') !== prevWansSig) renderAccessDevices(lastAccessRes);
            [
                { k: 'Lưu lượng cổng WAN (Tải xuống)', v: fmtRateTxt(totRxMbps) + ' Mbps', c: '#0284c7' },
                { k: 'Lưu lượng cổng WAN (Tải lên)', v: fmtRateTxt(totTxMbps) + ' Mbps', c: '#7c3aed' },
                { k: 'Ưu tiên Ping Thấp (Game / Bank)', v: 'Slot #' + (st.game_wan_slot || '-') + (cfg.game_wan ? (' (' + cfg.game_wan + ')') : ' (Auto)'), c: '#0f766e', extra: quickPingSel },
                (function() {
                    var om = sys.offload_mode || '';
                    if (om === 'nss_ecm' || sys.nss_ecm) {
                        var nf = (typeof sys.nss_flows === 'number') ? (' (' + sys.nss_flows + ' flows)') : '';
                        return { k: 'Tăng tốc Offload', v: '🚀 NSS/ECM Bật' + nf, c: '#059669' };
                    }
                    if (om === 'mtk_hnat' || sys.mtk_hnat) {
                        return { k: 'Tăng tốc Offload', v: '🚀 HNAT Bật', c: '#059669' };
                    }
                    if (sys.flow_hw && sys.flow_sw) return { k: 'Tăng tốc Offload', v: '🚀 HW + SW Bật (fw4)', c: '#0284c7' };
                    if (sys.flow_sw) return { k: 'Tăng tốc Offload', v: sys.nss_drv ? (st.enabled ? '🚀 NSS Wi-Fi/DP + fw4 SW (ECM nhường Multi-WAN)' : '🚀 NSS Wi-Fi/DP + fw4 SW') : '⚡ SW Bật (fw4)', c: sys.nss_drv ? '#059669' : '#0284c7' };
                    if (sys.flow_hw) return { k: 'Tăng tốc Offload', v: '🚀 HW Bật (fw4)', c: '#0284c7' };
                    var rMap = { passwall: 'PassWall', mwan: 'Multi-WAN', ttl: 'TTL' };
                    var parts = String(sys.offload_reason || '').split('+').filter(Boolean).map(function(x) { return rMap[x] || x; });
                    var vTxt = '🛡️ CPU';
                    if (parts.length) vTxt += (sys.nss_drv ? ' (Dừng NSS: ' : ' (Tắt Offload: ') + parts.join(' + ') + ')';
                    else if (sys.nss_drv) vTxt += ' (Tạm dừng NSS)';
                    return { k: 'Tăng tốc Offload', v: vTxt, c: '#334155' };
                })()
            ].forEach(function(tile) {
                var ch = [
                    E('div', { style: 'font-size: 11.5px; font-weight: 700; color: #64748b;' }, [ txt(tile.k) ]),
                    E('div', { style: 'font-size: 17px; font-weight: 850; color: ' + tile.c + '; margin-top: 3px;' }, [ txt(tile.v) ])
                ];
                if (tile.extra) ch.push(tile.extra);
                summaryRow.appendChild(E('div', { style: 'background: #ffffff; border: 1.5px solid #e2e8f0; border-radius: 12px; padding: 12px 14px;' }, ch));
            });

            var activeUplinks = Array.isArray(sys.wifi_uplinks) ? sys.wifi_uplinks : [];
            clearEl(wifiActiveList);
            if (activeUplinks.length) {
                setText(wifiStatusText, '✅ Đang ghép ' + activeUplinks.length + ' sóng Wi-Fi/Mesh phụ vào gộp băng thông' + (sys.wed_enable === 'Y' ? ' — ⚠️ WED=Y trên mt7915e, cần tắt wed_enable=N để STA RX hoạt động!' : ':'));
                wifiDiscBtn.style.display = 'inline-block';
                activeUplinks.forEach(function(ul) {
                    var rmBtn = E('button', {
                        class: 'btn',
                        style: 'margin-left: 8px; padding: 2px 7px; font-size: 11px; border-radius: 6px; border: 1px solid #fca5a5; background: #fef2f2; color: #b91c1c; font-weight: 700; cursor: pointer;',
                        click: function() {
                            rmBtn.disabled = true;
                            callMwanSetWifi('disconnect', ul.device || ul.section, '', '', '', '', '').then(function(r) {
                                rmBtn.disabled = false;
                                if (notifyRpc(r, 'Đã ngắt sóng ' + ul.ssid + '!')) setTimeout(refreshStatus, 2500);
                            }).catch(function() { rmBtn.disabled = false; });
                        }
                    }, [ txt('✖ Ngắt') ]);
                    wifiActiveList.appendChild(E('div', {
                        style: 'display: inline-flex; align-items: center; padding: 5px 10px; border-radius: 999px; background: ' + (ul.disabled ? '#fef3c7' : '#ecfdf5') + '; border: 1px solid ' + (ul.disabled ? '#f59e0b' : '#10b981') + '; font-size: 12px; font-weight: 700; color: #0f172a;'
                    }, [
                        txt((ul.disabled ? '⏸ ' : '📡 ') + ul.ssid + ' (' + ul.device + ' • ' + ul.net_iface + ')'),
                        rmBtn
                    ]));
                });
            } else if (sys.wifi_uplink_ssid) {
                setText(wifiStatusText, '✅ Đang ghép sóng phụ: ' + sys.wifi_uplink_ssid + ' (' + (sys.wifi_uplink_device || '') + ')' + (sys.wed_enable === 'Y' ? ' — ⚠️ WED=Y trên mt7915e, cần tắt wed_enable=N để STA RX hoạt động!' : ''));
                wifiDiscBtn.style.display = 'inline-block';
            } else {
                setText(wifiStatusText, 'Chưa ghép sóng Wi-Fi/Mesh phụ. Bấm Quét Sóng để thêm 1 hoặc nhiều đường Wi-Fi/Mesh gộp cùng 5G / Cáp quang / USB.');
                wifiDiscBtn.style.display = 'none';
            }

            syncWanPickSelects(quickPingSel, wans, lowPingPending ? lowPingTarget : (cfg.game_wan || ''));
            quickPingSel.disabled = !!lowPingPending || isClusterView;
            syncWanPickSelects(inpGameWan, wans, advHydrated ? undefined : (cfg.game_wan || ''));
            syncWanPickSelects(inpBankWan, wans, advHydrated ? undefined : (cfg.bank_wan || ''));
            if (!advHydrated) {
                advHydrated = true;
                selWeightMode.value = cfg.weight_mode || 'auto';
                selAllowWg.value = cfg.allow_wg_wans ? '1' : '0';
                selAllowDonor.value = (cfg.allow_mesh_donor_wans === false) ? '0' : '1';
                selIpv6.value = cfg.ipv6_mode || 'block_leak';
                selMss.value = cfg.mss_clamp === false ? '0' : '1';
                selAutoShift.value = cfg.auto_lan_shift === false ? '0' : '1';
                inpGameWan.value = cfg.game_wan || '';
                inpBankWan.value = cfg.bank_wan || '';
                inpHoldSec.value = String(cfg.banking_hold_sec != null ? cfg.banking_hold_sec : 20);
                inpGameHosts.value = cfg.game_hosts || '';
                inpBankHosts.value = cfg.banking_hosts || '';
                if (cfg.wwan_cake_up_mbps != null) inpCakeUp.value = String(cfg.wwan_cake_up_mbps);
            }
            if (cakeStatusSpan) setText(cakeStatusSpan, cfg.wwan_cake_en ? ('🟢 Đang bật (' + (cfg.wwan_cake_up_mbps || 45) + ' Mbps)') : '⚪ Đang tắt');

            setText(logPre, (Array.isArray(res.logs) && res.logs.length) ? res.logs.join('\n') : 'Chưa có nhật ký.');
        }

        var pollFailStreak = 0;
        function refreshStatus() {
            if (polling) return;
            polling = true;
            var reqSeq = pollSeq;
            var settled = false;
            var guardTimer = setTimeout(function() {
                if (!settled) {
                    settled = true;
                    polling = false;
                    pollFailStreak++;
                    if (!currentData || pollFailStreak >= 2) {
                        setText(headerStatus, '⚠️ Chậm phản hồi Multi-WAN — Đang tự thử lại...');
                        headerStatus.style.background = '#fef3c7';
                        headerStatus.style.color = '#92400e';
                    }
                }
            }, 8000);
            callMwanStatus().then(function(res) {
                if (settled) return;
                settled = true;
                clearTimeout(guardTimer);
                polling = false;
                if (reqSeq !== pollSeq) return;
                if (res && res.success) {
                    pollFailStreak = 0;
                    renderData(res);
                } else {
                    pollFailStreak++;
                    if (!currentData || pollFailStreak >= 2) {
                        setText(headerStatus, '⚠️ Chưa lấy được trạng thái Multi-WAN — Đang tự thử lại...');
                        headerStatus.style.background = '#fef3c7';
                        headerStatus.style.color = '#92400e';
                    }
                }
            }).catch(function(err) {
                if (settled) return;
                settled = true;
                clearTimeout(guardTimer);
                polling = false;
                pollFailStreak++;
                if (!currentData || pollFailStreak >= 2) {
                    var msg = String((err && err.message) || err || '');
                    var hint = /403|denied|session|auth/i.test(msg)
                        ? '🔒 Hết phiên đăng nhập — Hãy bấm F5 tải lại trang!'
                        : '⚠️ Mất kết nối tới Router — Đang tự thử lại...';
                    setText(headerStatus, hint);
                    headerStatus.style.background = '#fee2e2';
                    headerStatus.style.color = '#991b1b';
                }
            });
        }

        var accScanBtn = E('button', {
            class: 'btn cbi-button-action',
            click: function() { refreshAccessList(); }
        }, [ txt('🔄 Quét Thiết Bị LAN / Wi-Fi') ]);
        accessCard.appendChild(E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px;' }, [
            E('div', {}, [
                E('div', { style: 'font-size: 14.5px; font-weight: 800; color: #0f172a;' }, [ txt('🛡️ Kiểm Soát Thiết Bị Truy Cập (Chặn Mạng • Giờ Ngủ • Ghim WAN)') ]),
                E('div', { style: 'font-size: 12px; color: #64748b; margin-top: 2px;' }, [ txt('Cắt Internet tức thì kể cả khi đang bật HW Offload, hẹn giờ ngủ theo khung giờ hoặc ghim riêng 1 máy đi cáp quang / 5G.') ])
            ]),
            accScanBtn
        ]));
        accessCard.appendChild(accessListWrap);

        function renderAccessDevices(res) {
            lastAccessRes = res;
            clearEl(accessListWrap);
            var devs = (res && Array.isArray(res.devices)) ? res.devices : [];
            if (!devs.length) {
                accessListWrap.appendChild(E('div', { style: 'color: #64748b; font-size: 12.5px;' }, [ txt('Chưa phát hiện thiết bị nào trong mạng LAN.') ]));
                return;
            }
            devs.forEach(function(d) {
                var isBlk = !!d.blocked_now;
                var rowBg = isBlk ? '#fef2f2' : '#f8fafc';
                var rowBd = isBlk ? '#fca5a5' : '#e2e8f0';
                var modeSel = E('select', { class: 'cbi-input-select', style: 'padding: 4px 8px; font-size: 12px;' }, [
                    E('option', { value: 'allow' }, [ txt('🟢 Cho phép') ]),
                    E('option', { value: 'block' }, [ txt('🚫 Chặn Internet') ]),
                    E('option', { value: 'schedule' }, [ txt('⏰ Hẹn giờ chặn') ])
                ]);
                modeSel.value = d.mode || 'allow';

                var inpStart = E('input', { type: 'time', class: 'cbi-input-text', value: d.sched_start || '22:30', style: 'width: 92px; padding: 3px 6px; font-size: 12px;' });
                var inpEnd   = E('input', { type: 'time', class: 'cbi-input-text', value: d.sched_end || '06:30', style: 'width: 92px; padding: 3px 6px; font-size: 12px;' });
                var schedBox = E('span', { style: 'display: ' + (modeSel.value === 'schedule' ? 'inline-flex' : 'none') + '; gap: 4px; align-items: center;' }, [
                    inpStart, txt('→'), inpEnd
                ]);
                modeSel.addEventListener('change', function() {
                    schedBox.style.display = modeSel.value === 'schedule' ? 'inline-flex' : 'none';
                });

                var pinSel = E('select', { class: 'cbi-input-select', style: 'padding: 4px 8px; font-size: 12px;' }, [
                    E('option', { value: '' }, [ txt('WAN: Tự động gộp') ])
                ]);
                knownWanIfaces.forEach(function(wn) {
                    pinSel.appendChild(E('option', { value: wn }, [ txt('Ghim: ' + wn) ]));
                });
                if (d.pin_wan && knownWanIfaces.indexOf(d.pin_wan) === -1) {
                    pinSel.appendChild(E('option', { value: d.pin_wan }, [ txt('Ghim: ' + d.pin_wan) ]));
                }
                pinSel.value = d.pin_wan || '';

                var applyRow = function(forceMode) {
                    var mUse = forceMode || modeSel.value;
                    modeSel.value = mUse;
                    schedBox.style.display = mUse === 'schedule' ? 'inline-flex' : 'none';
                    callAccessSet(d.mac, d.name || '', mUse, inpStart.value || '22:30', inpEnd.value || '06:30', pinSel.value || '').then(function(r) {
                        notifyRpc(r, 'Đã cập nhật quy tắc cho ' + (d.name || d.mac));
                        refreshAccessList();
                    }).catch(function() {});
                };

                var quickBtn = E('button', {
                    class: 'btn',
                    style: 'padding: 4px 10px; font-size: 12px; font-weight: 700; border-radius: 7px; border: none; cursor: pointer; background: ' + (isBlk ? '#059669' : '#dc2626') + '; color: #fff;',
                    click: function() { applyRow(isBlk ? 'allow' : 'block'); }
                }, [ txt(isBlk ? '🔓 Bỏ Chặn / Mở Mạng' : '🚫 Chặn Ngay') ]);

                var saveBtn = E('button', {
                    class: 'btn cbi-button-save',
                    style: 'padding: 4px 10px; font-size: 12px;',
                    click: function() { applyRow(); }
                }, [ txt('💾 Lưu') ]);

                var wolBtn = E('button', {
                    class: 'btn',
                    title: 'Gửi gói đánh thức Wake-on-LAN (UDP:9) tới MAC này',
                    style: 'padding: 4px 9px; font-size: 12px; font-weight: 700; border-radius: 7px; border: 1px solid #cbd5e1; background: #fffbeb; color: #b45309; cursor: pointer;',
                    click: function() {
                        callWakeDevice(d.mac).then(function(r) {
                            notifyRpc(r, 'Đã gửi Wake-on-LAN tới ' + (d.name || d.mac));
                        }).catch(function(e) {
                            ui.addNotification(null, E('p', {}, [ '❌ Lỗi WoL: ' + String(e && e.message || e) ]), 'error');
                        });
                    }
                }, [ txt('⚡ Đánh thức') ]);

                var policyNote = (d.policy_blocked && !isBlk) ? ' [Chính sách: Chờ mở/lịch]' : (d.mode === 'schedule' ? (' [Lịch ' + (d.sched_start || '22:30') + '→' + (d.sched_end || '06:30') + ']') : '');
                accessListWrap.appendChild(E('div', {
                    style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px; padding: 10px 12px; margin-bottom: 8px; border-radius: 10px; background: ' + rowBg + '; border: 1.5px solid ' + rowBd + ';'
                }, [
                    E('div', { style: 'min-width: 190px;' }, [
                        E('div', { style: 'font-weight: 800; font-size: 13px; color: #0f172a;' }, [ txt((d.online ? '🟢 ' : '⚪ ') + (d.name || d.mac) + (isBlk ? ' [ĐANG CHẶN]' : policyNote)) ]),
                        E('div', { style: 'font-size: 11.5px; color: #475569;' }, [ txt('IP: ' + (d.ip || '-') + '  •  MAC: ' + d.mac + (isBlk && (res && res.nft_active) ? '  •  nftables chặn cứng' : '')) ])
                    ]),
                    E('div', { style: 'display: flex; flex-wrap: wrap; gap: 6px; align-items: center;' }, [
                        modeSel, schedBox, pinSel, saveBtn, wolBtn, quickBtn
                    ])
                ]));
            });
        }

        function refreshAccessList() {
            callAccessList().then(renderAccessDevices).catch(function() {});
        }

        var passwallCard = pwHub.renderCard({ onActionDone: refreshStatus });

        // Collapsible Protection & Optimization Utility Card: AdShield + Clean DNS + Device Optimizer + 5G CAKE Egress
        var shieldBody = E('div', { style: 'display:none; margin-top:12px; padding-top:12px; border-top:1px dashed #cbd5e1;' });
        var shieldStatusSpan = E('span', { style: 'font-size:12px; color:#475569; font-weight:700;' }, [ txt('Bấm mở để quản trị AdShield, Clean DNS, Tối ưu Chip & CAKE Upload 5G') ]);
        var adInfoDiv = E('div', { style: 'font-size:12.5px; color:#334155; margin-bottom:8px;' }, [ txt('⏳ Đang tải trạng thái AdShield...') ]);
        var optInfoDiv = E('div', { style: 'font-size:12.5px; color:#334155; margin-bottom:8px;' }, [ txt('⏳ Đang tải thông số phần cứng...') ]);
        var inpDomain = E('input', { type: 'text', class: 'cbi-input-text', placeholder: 'vd: vcbdigibank.vietcombank.com.vn', style: 'min-width:230px; font-size:12px;' });
        var inpCakeUp = E('input', { type: 'number', class: 'cbi-input-text', value: '45', min: '5', max: '1000', style: 'width:82px; font-size:12px;' });
        var cakeStatusSpan = E('span', { style: 'font-size:11.5px; font-weight:700; color:#64748b;' }, [ txt('') ]);
        var adStateCache = {};

        function refreshShieldOpt() {
            callAdStatus().then(function(r) {
                adStateCache = r || {};
                clearEl(adInfoDiv);
                adInfoDiv.appendChild(txt(
                    'AdShield: ' + (adStateCache.active ? ('🟢 BẬT (' + (adStateCache.rules || 0) + ' luật)') : '⚪ TẮT') +
                    '  •  Family SafeSearch: ' + (adStateCache.family ? '🟢 BẬT' : '⚪ TẮT') +
                    '  •  Clean DNS: ' + (adStateCache.clean_dns ? '🟢 BẬT' : '⚪ TẮT')
                ));
            }).catch(function() {});
            callOptStatus().then(function(o) {
                if (!o) return;
                clearEl(optInfoDiv);
                optInfoDiv.appendChild(txt(
                    'SoC: ' + (o.soc_label || o.soc_type || '?') + ' (' + (o.cores || '?') + ' nhân)  •  RAM: ' +
                    (o.mem_avail_mb || 0) + '/' + (o.mem_total_mb || 0) + ' MB (' + (o.ram_tier || '') + ')' +
                    '  •  ZRAM: ' + (o.zram_mb || 0) + ' MB  •  TCP: ' + (o.tcp_cc || 'cubic') +
                    '  •  Offload: ' + (o.offload_mode || 'cpu') + '  •  Nhiệt: ' + (o.temp_c || 'N/A') + '°C'
                ));
            }).catch(function() {});
        }

        shieldBody.appendChild(E('div', { style: 'display:grid; grid-template-columns:repeat(auto-fit, minmax(290px, 1fr)); gap:12px;' }, [
            E('div', { style: 'padding:12px; border-radius:10px; background:#f8fafc; border:1px solid #e2e8f0;' }, [
                E('div', { style: 'font-weight:800; font-size:13px; color:#0f172a; margin-bottom:6px;' }, [ txt('🛡️ Micro AdShield & Clean DNS (0 KB RAM nền)') ]),
                adInfoDiv,
                E('div', { style: 'display:flex; flex-wrap:wrap; gap:6px; margin-bottom:8px;' }, [
                    E('button', { class: 'btn cbi-button-apply', style: 'font-size:12px;', click: function() { callAdToggle(adStateCache.active ? 'off' : 'on').then(function(r) { notifyRpc(r, 'Đã đổi trạng thái AdShield'); refreshShieldOpt(); }); } }, [ txt('🔄 Bật / Tắt AdShield') ]),
                    E('button', { class: 'btn', style: 'font-size:12px;', click: function() { callAdFamily(adStateCache.family ? 'off' : 'on').then(function(r) { notifyRpc(r, 'Đã đổi Family SafeSearch'); refreshShieldOpt(); }); } }, [ txt('👨‍👩‍👧 Family') ]),
                    E('button', { class: 'btn', style: 'font-size:12px;', click: function() { callAdCleanDns(adStateCache.clean_dns ? 'off' : 'on').then(function(r) { notifyRpc(r, 'Đã đổi Clean DNS'); refreshShieldOpt(); }); } }, [ txt('🌐 Clean DNS') ]),
                    E('button', { class: 'btn', style: 'font-size:12px;', click: function() { callAdUpdate().then(function(r) { notifyRpc(r, 'Đang cập nhật bộ lọc AdShield...'); }); } }, [ txt('⬇️ Cập nhật bộ lọc') ])
                ]),
                E('div', { style: 'display:flex; flex-wrap:wrap; gap:6px; align-items:center;' }, [
                    inpDomain,
                    E('button', { class: 'btn cbi-button-save', style: 'font-size:12px;', click: function() { var dm = (inpDomain.value || '').trim(); if (!dm) return; callAdAllow(dm).then(function(r) { notifyRpc(r, 'Đã cho phép ' + dm); inpDomain.value = ''; refreshShieldOpt(); }); } }, [ txt('✅ Cho phép (Whitelist)') ]),
                    E('button', { class: 'btn cbi-button-negative', style: 'font-size:12px;', click: function() { var dm = (inpDomain.value || '').trim(); if (!dm) return; callAdBlock(dm).then(function(r) { notifyRpc(r, 'Đã chặn ' + dm); inpDomain.value = ''; refreshShieldOpt(); }); } }, [ txt('🚫 Chặn') ])
                ])
            ]),
            E('div', { style: 'padding:12px; border-radius:10px; background:#f8fafc; border:1px solid #e2e8f0;' }, [
                E('div', { style: 'font-weight:800; font-size:13px; color:#0f172a; margin-bottom:6px;' }, [ txt('⚙️ Tối Ưu Chip & Chống Lag Upload 5G (CAKE Egress)') ]),
                optInfoDiv,
                E('div', { style: 'display:flex; flex-wrap:wrap; gap:6px; margin-bottom:10px;' }, [
                    E('button', { class: 'btn cbi-button-apply', style: 'font-size:12px;', click: function() { callOptApply().then(function(r) { notifyRpc(r, 'Đã áp dụng tối ưu phần cứng'); refreshShieldOpt(); }); } }, [ txt('⚡ Tối ưu SoC/ZRAM/BBR') ]),
                    E('button', { class: 'btn', style: 'font-size:12px;', click: function() { callOptReset().then(function(r) { notifyRpc(r, 'Đã khôi phục mặc định'); refreshShieldOpt(); }); } }, [ txt('↩️ Mặc định') ])
                ]),
                E('div', { style: 'display:flex; flex-wrap:wrap; gap:6px; align-items:center; padding-top:8px; border-top:1px solid #e2e8f0;' }, [
                    E('span', { style: 'font-size:12px; font-weight:700; color:#0f766e;' }, [ txt('📶 CAKE Upload 5G (Mbps):') ]),
                    inpCakeUp,
                    E('button', { class: 'btn cbi-button-apply', style: 'font-size:12px;', click: function() { callSetWwanCake(true, String(inpCakeUp.value || '45')).then(function(r) { notifyRpc(r, 'Đã bật CAKE Egress 5G'); refreshStatus(); }); } }, [ txt('🚀 Bật CAKE 5G') ]),
                    E('button', { class: 'btn', style: 'font-size:12px;', click: function() { callSetWwanCake(false, String(inpCakeUp.value || '45')).then(function(r) { notifyRpc(r, 'Đã tắt CAKE Egress 5G'); refreshStatus(); }); } }, [ txt('Tắt') ]),
                    cakeStatusSpan
                ]),
                E('div', { style: 'font-size:11px; color:#64748b; margin-top:4px;' }, [ txt('Chỉ gắn CAKE chiều tải lên trên cổng 5G WWAN chống lag khi NVR đẩy clip — giữ nguyên 100% tốc độ phần cứng LAN NSS/WED/PPE.') ])
            ])
        ]));

        var shieldExpanded = false;
        var shieldToggleBtn = E('button', {
            class: 'btn',
            style: 'font-size:12px; font-weight:800;',
            click: function() {
                shieldExpanded = !shieldExpanded;
                shieldBody.style.display = shieldExpanded ? 'block' : 'none';
                shieldToggleBtn.textContent = shieldExpanded ? 'Thu gọn ▴' : 'Mở tiện ích ▾';
                if (shieldExpanded) refreshShieldOpt();
            }
        }, [ txt('Mở tiện ích ▾') ]);

        var shieldCard = E('div', { style: 'background:#ffffff; border:1.5px solid #cbd5e1; border-radius:14px; padding:14px 16px; margin-bottom:16px;' }, [
            E('div', { style: 'display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:8px;' }, [
                E('div', {}, [
                    E('div', { style: 'font-size:14.5px; font-weight:800; color:#0f172a;' }, [ txt('🛡️ Tiện Ích Chặn Quảng Cáo (AdShield), Tối Ưu Chip & Chống Lag 5G') ]),
                    shieldStatusSpan
                ]),
                shieldToggleBtn
            ]),
            shieldBody
        ]);

        pane.appendChild(E('div', {
            style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 12px; background: #ffffff; border: 1.5px solid #cbd5e1; border-radius: 14px; padding: 16px 18px; margin-bottom: 16px;'
        }, [
            E('div', {}, [
                E('div', { style: 'font-size: 17px; font-weight: 850; color: #0f172a;' }, [ txt('🚀 Gộp Băng Thông Tự Động A–Z (Đa Nguồn 2–14 WAN & Auto-Failover)') ]),
                E('div', { style: 'margin-top: 6px; display: flex; flex-wrap: wrap; align-items: center; gap: 6px;' }, [headerStatus, lanAddrBadge])
            ]),
            E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap; align-items: center;' }, [benchBtn, netMatrixBtn, toggleBtn])
        ]));
        pane.appendChild(aggStateBanner);
        pane.appendChild(redirectBanner);
        pane.appendChild(safeModeBanner);
        pane.appendChild(shiftInfoBanner);
        pane.appendChild(linkWarnBanner);
        pane.appendChild(collisionBanner);
        pane.appendChild(modeBar);
        pane.appendChild(prioWanBar);
        pane.appendChild(flowDiagramCard);
        pane.appendChild(summaryRow);
        pane.appendChild(wanGrid);
        pane.appendChild(wifiCard);
        pane.appendChild(passwallCard);
        pane.appendChild(accessCard);
        pane.appendChild(shieldCard);
        pane.appendChild(advWrap);

        pane._onShow = function() {
            refreshStatus();
            if (passwallCard && passwallCard._refresh) passwallCard._refresh();
            refreshAccessList();
            if (!pollTimer) {
                pollTimer = setInterval(function() {
                    if (!pane.isConnected) {
                        clearInterval(pollTimer);
                        pollTimer = null;
                        return;
                    }
                    if (!document.hidden && pane.style.display !== 'none') refreshStatus();
                }, 4000);
            }
        };

        return pane;
    }
});
