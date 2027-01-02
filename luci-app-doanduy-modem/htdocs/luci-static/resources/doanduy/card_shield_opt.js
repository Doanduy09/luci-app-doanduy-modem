// Shared Collapsible Utility Card: Micro AdShield & Clean DNS + Chip Optimizer + 5G CAKE Egress
'use strict';
'require baseclass';
'require rpc';
'require ui';

var callSetWwanCake = rpc.declare({ object: 'doanduy.mwan', method: 'setWwanCake', params: ['enable', 'up_mbps'], expect: {} });
var callAdStatus    = rpc.declare({ object: 'doanduy.adshield', method: 'status', expect: {} });
var callAdToggle    = rpc.declare({ object: 'doanduy.adshield', method: 'toggle', params: ['action'], expect: {} });
var callAdFamily    = rpc.declare({ object: 'doanduy.adshield', method: 'family', params: ['action'], expect: {} });
var callAdCleanDns  = rpc.declare({ object: 'doanduy.adshield', method: 'cleanDns', params: ['action'], expect: {} });
var callAdUpdate    = rpc.declare({ object: 'doanduy.adshield', method: 'update', expect: {} });
var callAdAllow     = rpc.declare({ object: 'doanduy.adshield', method: 'addAllow', params: ['domain'], expect: {} });
var callAdBlock     = rpc.declare({ object: 'doanduy.adshield', method: 'addBlock', params: ['domain'], expect: {} });
var callOptStatus   = rpc.declare({ object: 'doanduy.opt', method: 'status', expect: {} });
var callOptApply    = rpc.declare({ object: 'doanduy.opt', method: 'apply', expect: {} });
var callOptReset    = rpc.declare({ object: 'doanduy.opt', method: 'reset', expect: {} });

function txt(s) {
    return document.createTextNode(String(s == null ? '' : s));
}

function setText(el, s) {
    el.textContent = String(s == null ? '' : s);
}

function clearEl(el) {
    while (el.firstChild) el.removeChild(el.firstChild);
}

function defaultNotifyRpc(res, fallbackOk) {
    var ok = !!(res && res.success);
    var msg = (res && res.message) ? String(res.message) : (ok ? fallbackOk : 'Thao tác thất bại!');
    ui.addNotification(null, E('p', {}, [ txt(msg) ]), ok ? 'info' : 'danger');
    return ok;
}

return baseclass.extend({
    renderCard: function(opts) {
        opts = opts || {};
        var hasAdshield = opts.hasAdshield === true;
        var hasMwan = opts.hasMwan === true;
        var onCakeChanged = (typeof opts.onCakeChanged === 'function') ? opts.onCakeChanged : function() {};
        var notifyRpc = (typeof opts.notifyRpc === 'function') ? opts.notifyRpc : defaultNotifyRpc;

        var titleParts = [];
        var subParts = [];
        if (hasAdshield) {
            titleParts.push('Chặn Quảng Cáo (AdShield)');
            subParts.push('AdShield, Clean DNS');
        }
        titleParts.push('Tối Ưu Chip');
        subParts.push('Tối ưu Chip');
        if (hasMwan) {
            titleParts.push('Chống Lag 5G');
            subParts.push('CAKE Upload 5G');
        }
        var headerTitle = (hasAdshield ? '🛡️ Tiện Ích ' : '⚙️ ') + titleParts.join(', ').replace(/, ([^,]+)$/, ' & $1');
        var headerSub = 'Bấm mở để quản trị ' + subParts.join(', ').replace(/, ([^,]+)$/, ' & $1');

        var shieldBody = E('div', { style: 'display:none; margin-top:12px; padding-top:12px; border-top:1px dashed #cbd5e1;' });
        var shieldStatusSpan = E('span', { style: 'font-size:12px; color:#475569; font-weight:700;' }, [ txt(headerSub) ]);
        var adInfoDiv = E('div', { style: 'font-size:12.5px; color:#334155; margin-bottom:8px;' }, [ txt('⏳ Đang tải trạng thái AdShield...') ]);
        var optInfoDiv = E('div', { style: 'font-size:12.5px; color:#334155; margin-bottom:8px;' }, [ txt('⏳ Đang tải thông số phần cứng...') ]);
        var inpDomain = E('input', { type: 'text', class: 'cbi-input-text', placeholder: 'vd: vcbdigibank.vietcombank.com.vn', style: 'min-width:230px; font-size:12px;' });
        var inpCakeUp = E('input', { type: 'number', class: 'cbi-input-text', value: '45', min: '5', max: '1000', style: 'width:82px; font-size:12px;' });
        var cakeStatusSpan = E('span', { style: 'font-size:11.5px; font-weight:700; color:#64748b;' }, [ txt('') ]);
        var adStateCache = {};

        function refreshShieldOpt() {
            if (hasAdshield) {
                callAdStatus().then(function(r) {
                    adStateCache = r || {};
                    clearEl(adInfoDiv);
                    adInfoDiv.appendChild(txt(
                        'AdShield: ' + (adStateCache.active ? ('🟢 BẬT (' + (adStateCache.rules || 0) + ' luật)') : '⚪ TẮT') +
                        '  •  Family SafeSearch: ' + (adStateCache.family ? '🟢 BẬT' : '⚪ TẮT') +
                        '  •  Clean DNS: ' + (adStateCache.clean_dns ? '🟢 BẬT' : '⚪ TẮT')
                    ));
                }).catch(function() {});
            }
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

        var gridItems = [];
        if (hasAdshield) {
            gridItems.push(E('div', { style: 'padding:12px; border-radius:10px; background:#f8fafc; border:1px solid #e2e8f0;' }, [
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
            ]));
        }

        var optChildren = [
            E('div', { style: 'font-weight:800; font-size:13px; color:#0f172a; margin-bottom:6px;' }, [ txt(hasMwan ? '⚙️ Tối Ưu Chip & Chống Lag Upload 5G (CAKE Egress)' : '⚙️ Tối Ưu Chip (SoC/ZRAM/BBR)') ]),
            optInfoDiv,
            E('div', { style: 'display:flex; flex-wrap:wrap; gap:6px; margin-bottom:' + (hasMwan ? '10px' : '0') + ';' }, [
                E('button', { class: 'btn cbi-button-apply', style: 'font-size:12px;', click: function() { callOptApply().then(function(r) { notifyRpc(r, 'Đã áp dụng tối ưu phần cứng'); refreshShieldOpt(); }); } }, [ txt('⚡ Tối ưu SoC/ZRAM/BBR') ]),
                E('button', { class: 'btn', style: 'font-size:12px;', click: function() { callOptReset().then(function(r) { notifyRpc(r, 'Đã khôi phục mặc định'); refreshShieldOpt(); }); } }, [ txt('↩️ Mặc định') ])
            ])
        ];
        if (hasMwan) {
            optChildren.push(E('div', { style: 'display:flex; flex-wrap:wrap; gap:6px; align-items:center; padding-top:8px; border-top:1px solid #e2e8f0;' }, [
                E('span', { style: 'font-size:12px; font-weight:700; color:#0f766e;' }, [ txt('📶 CAKE Upload 5G (Mbps):') ]),
                inpCakeUp,
                E('button', { class: 'btn cbi-button-apply', style: 'font-size:12px;', click: function() { callSetWwanCake(true, String(inpCakeUp.value || '45')).then(function(r) { notifyRpc(r, 'Đã bật CAKE Egress 5G'); onCakeChanged(); }); } }, [ txt('🚀 Bật CAKE 5G') ]),
                E('button', { class: 'btn', style: 'font-size:12px;', click: function() { callSetWwanCake(false, String(inpCakeUp.value || '45')).then(function(r) { notifyRpc(r, 'Đã tắt CAKE Egress 5G'); onCakeChanged(); }); } }, [ txt('Tắt') ]),
                cakeStatusSpan
            ]));
            optChildren.push(E('div', { style: 'font-size:11px; color:#64748b; margin-top:4px;' }, [ txt('Chỉ gắn CAKE chiều tải lên trên cổng 5G WWAN chống lag khi NVR đẩy clip — giữ nguyên 100% tốc độ phần cứng LAN NSS/WED/PPE.') ]));
        }
        gridItems.push(E('div', { style: 'padding:12px; border-radius:10px; background:#f8fafc; border:1px solid #e2e8f0;' }, optChildren));
        shieldBody.appendChild(E('div', { style: 'display:grid; grid-template-columns:repeat(auto-fit, minmax(290px, 1fr)); gap:12px;' }, gridItems));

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

        var card = E('div', { style: 'background:#ffffff; border:1.5px solid #cbd5e1; border-radius:14px; padding:14px 16px; margin:16px 0;' }, [
            E('div', { style: 'display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:8px;' }, [
                E('div', {}, [
                    E('div', { style: 'font-size:14.5px; font-weight:800; color:#0f172a;' }, [ txt(headerTitle) ]),
                    shieldStatusSpan
                ]),
                shieldToggleBtn
            ]),
            shieldBody
        ]);
        card._refresh = refreshShieldOpt;
        card._updateCakeStatus = function(cfg) {
            if (!hasMwan || !cfg) return;
            if (cfg.wwan_cake_up_mbps != null) inpCakeUp.value = String(cfg.wwan_cake_up_mbps);
            setText(cakeStatusSpan, cfg.wwan_cake_en ? ('🟢 Đang bật (' + (cfg.wwan_cake_up_mbps || 45) + ' Mbps)') : '⚪ Đang tắt');
        };
        return card;
    }
});
