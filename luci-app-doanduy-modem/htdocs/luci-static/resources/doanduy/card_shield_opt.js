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
var callOptDoctor   = rpc.declare({ object: 'doanduy.opt', method: 'doctor', expect: {} });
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

        var doctorBox = E('div', { style: 'display:none; margin-top:8px; padding:10px 12px; border-radius:8px; background:#ffffff; border:1px solid #cbd5e1; font-size:12px; color:#1e293b; line-height:1.5;' }, []);
        var lastDoctorText = '';

        function renderDoctorBox(d) {
            clearEl(doctorBox);
            doctorBox.style.display = 'block';
            if (!d || !d.success) {
                doctorBox.appendChild(E('div', { style: 'color:#b91c1c; font-weight:700;' }, [ txt('❌ Không đọc được chẩn đoán phần cứng / fastpath.') ]));
                lastDoctorText = '';
                return;
            }
            var isSwOnly = (d.offload_mode === 'fw4_sw');
            var vMap = {
                'FASTPATH_ACTIVE': { lbl: isSwOnly ? '🟢 FASTPATH NHÂN (SW FLOW OFFLOAD)' : '🟢 FASTPATH PHẦN CỨNG ĐANG CHẠY', col: '#166534', bg: '#dcfce7' },
                'FASTPATH_READY_IDLE': { lbl: isSwOnly ? '🔵 SW FLOW OFFLOAD SẴN SÀNG' : '🔵 FASTPATH SẴN SÀNG (CHỜ TẢI)', col: '#1d4ed8', bg: '#dbeafe' },
                'FASTPATH_YIELDED': { lbl: '🟠 TẠM NHƯỜNG MULTI-WAN / TUNNEL', col: '#9a3412', bg: '#ffedd5' },
                'SOFTPATH_FALLBACK': { lbl: '🟡 ĐANG CHẠY CPU SOFT-PATH', col: '#92400e', bg: '#fef3c7' }
            };
            var bMap = {
                'proxy_tproxy_active': 'Proxy TProxy (PassWall/OpenClash/HomeProxy) đang bật',
                'stock_sqm_active': 'SQM/CAKE gốc đang bật (bóp nghẽn fastpath)',
                'conflicting_mwan3_active': 'mwan3 xung đột đang chạy',
                'batman_adv_loaded': 'Module batman_adv còn nạp (tốn RAM)',
                'overlay_readonly': 'Phân vùng /overlay đang Read-Only!',
                'conntrack_near_full': 'Bảng conntrack sắp đầy (>=85%)',
                'ppe_hw_flow_disabled': 'Hardware PPE Flow Offload đang tắt'
            };
            var vi = vMap[d.fastpath_verdict] || vMap['SOFTPATH_FALLBACK'];
            var blockers = (d.softpath_blockers && d.softpath_blockers !== 'none')
                ? String(d.softpath_blockers).split(',').map(function(k) { return bMap[k] || k; }).join('; ')
                : '0 xung đột / 0 nghẽn';
            var flowsTxt = d.hw_accel_flows_known ? String(d.hw_accel_flows || 0) : 'N/A';
            var flowsLbl = isSwOnly ? 'Luồng offload phần mềm: ' : 'Luồng phần cứng: ';
            var ovTxt = (d.overlay_rw ? 'RW' : 'RO') + (d.overlay_free_kb >= 0 ? (' · trống ' + Math.round(d.overlay_free_kb / 1024) + ' MB') : '');
            var tmpTxt = d.tmp_free_kb >= 0 ? (Math.round(d.tmp_free_kb / 1024) + ' MB trống') : 'N/A';
            var locksTxt = (d.locks_busy && d.locks_busy !== 'none') ? ('Đang bận: ' + d.locks_busy) : 'Tất cả khóa rảnh (0 contention)';
            lastDoctorText = [
                '[' + d.fastpath_verdict + '] ' + (d.hw_accel_engine || d.soc_label || '?'),
                flowsLbl + flowsTxt + ' | Conntrack: ' + (d.conntrack_used || 0) + '/' + (d.conntrack_max || 0) + ' (' + (d.conntrack_pct || 0) + '%)',
                'RAM: ' + (d.mem_avail_mb || 0) + '/' + (d.mem_total_mb || 0) + ' MB | Temp: ' + (d.temp_c || 'N/A') + 'C | TCP: ' + (d.tcp_cc || '?'),
                'Overlay: ' + ovTxt + ' | /tmp: ' + tmpTxt + ' | Mesh: ' + (d.mesh_role || 'standalone') + ' | RAT: ' + (d.wwan_rat || 'none'),
                'Locks: ' + locksTxt + ' | Blockers: ' + blockers
            ].join('\n');

            doctorBox.appendChild(E('div', { style: 'display:flex; justify-content:space-between; align-items:center; gap:8px; flex-wrap:wrap; margin-bottom:6px;' }, [
                E('span', { style: 'font-weight:800; padding:2px 8px; border-radius:999px; font-size:11.5px; color:' + vi.col + '; background:' + vi.bg + ';' }, [ txt(vi.lbl) ]),
                E('button', {
                    class: 'btn',
                    style: 'font-size:11px; padding:2px 8px;',
                    click: function() {
                        if (!lastDoctorText) return;
                        if (navigator.clipboard && navigator.clipboard.writeText) {
                            navigator.clipboard.writeText(lastDoctorText).then(function() {
                                ui.addNotification(null, E('p', {}, [ txt('Đã sao chép kết quả Bác Sĩ Fastpath (0-Leak)!') ]), 'info');
                            }).catch(function() {});
                        }
                    }
                }, [ txt('📋 Sao chép chẩn đoán') ])
            ]));
            doctorBox.appendChild(E('div', {}, [ txt('• Engine: ' + (d.hw_accel_engine || '?') + ' | ' + flowsLbl + flowsTxt + ' | Conntrack: ' + (d.conntrack_used || 0) + '/' + (d.conntrack_max || 0) + ' (' + (d.conntrack_pct || 0) + '%)') ]));
            doctorBox.appendChild(E('div', {}, [ txt('• Lưu trữ: /overlay ' + ovTxt + ' | /tmp ' + tmpTxt + ' | Mesh: ' + (d.mesh_role || 'standalone') + ' | Sóng: ' + (d.wwan_rat || 'none')) ]));
            doctorBox.appendChild(E('div', {}, [ txt('• Khóa & Xung đột: ' + locksTxt + ' | ' + blockers) ]));
        }

        var optChildren = [
            E('div', { style: 'font-weight:800; font-size:13px; color:#0f172a; margin-bottom:6px;' }, [ txt(hasMwan ? '⚙️ Tối Ưu Chip & Chống Lag Upload 5G (CAKE Egress)' : '⚙️ Tối Ưu Chip (SoC/ZRAM/BBR)') ]),
            optInfoDiv,
            E('div', { style: 'display:flex; flex-wrap:wrap; gap:6px; margin-bottom:' + (hasMwan ? '10px' : '0') + ';' }, [
                E('button', { class: 'btn cbi-button-apply', style: 'font-size:12px;', click: function() { callOptApply().then(function(r) { notifyRpc(r, 'Đã áp dụng tối ưu phần cứng'); refreshShieldOpt(); }); } }, [ txt('⚡ Tối ưu SoC/ZRAM/BBR') ]),
                E('button', { class: 'btn cbi-button-action', style: 'font-size:12px;', click: function(ev) {
                    var btn = ev.currentTarget;
                    btn.disabled = true;
                    callOptDoctor().then(function(d) {
                        btn.disabled = false;
                        renderDoctorBox(d);
                    }).catch(function() {
                        btn.disabled = false;
                        renderDoctorBox(null);
                    });
                } }, [ txt('🩺 Bác Sĩ Fastpath & Xung Đột') ]),
                E('button', { class: 'btn', style: 'font-size:12px;', click: function() { callOptReset().then(function(r) { notifyRpc(r, 'Đã khôi phục mặc định'); refreshShieldOpt(); }); } }, [ txt('↩️ Mặc định') ])
            ]),
            doctorBox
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
