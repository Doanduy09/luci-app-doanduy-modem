// [VERIFIED-GOLDEN] Shared Auto-Proxy Hub Component (PassWall2 / PassWall / HomeProxy / Nikki + Batch Nodes + Hybrid Binder)
'use strict';
'require baseclass';
'require rpc';
'require ui';

var callPwStatus     = rpc.declare({ object: 'doanduy.mwan', method: 'pwStatus', expect: {} });
var callPwQuickSetup = rpc.declare({ object: 'doanduy.mwan', method: 'pwQuickSetup', params: ['uri', 'bind_mode', 'bind_iface', 'proxy_mode', 'tcp_proxy_way', 'engine'], expect: {} });
var callPwAction     = rpc.declare({ object: 'doanduy.mwan', method: 'pwAction', params: ['action', 'engine'], expect: {} });

function txt(s) {
    return document.createTextNode(String(s == null ? '' : s));
}

function setText(el, s) {
    el.textContent = String(s == null ? '' : s);
}

function clearEl(el) {
    while (el.firstChild) el.removeChild(el.firstChild);
}

return baseclass.extend({
    renderCard: function(opts) {
        opts = opts || {};
        var onActionDone = (typeof opts.onActionDone === 'function') ? opts.onActionDone : function() {};

        var statusPill = E('span', { style: 'font-size: 11.5px; font-weight: 800; padding: 3px 10px; border-radius: 999px; background: #f1f5f9; color: #475569;' }, [ txt('⚪ Đang dò Proxy...') ]);
        var engineSel = E('select', { class: 'cbi-input-select', style: 'width: 100%; font-size: 12.5px; font-weight: 700;' }, [
            E('option', { value: 'auto' }, [ txt('🤖 Tự nhận diện App Proxy trong ROM') ])
        ]);
        var uriInput = E('textarea', {
            rows: '3',
            class: 'cbi-input-textarea',
            style: 'width: 100%; font-family: monospace; font-size: 11.5px; resize: vertical; line-height: 1.4;',
            placeholder: 'Dán 1 hoặc nhiều dòng Node (vless://, vmess://, trojan://, ss://, hy2://, tuic:// hoặc link sub)... Để trống nếu giữ node cũ.'
        });
        var modeSel = E('select', { class: 'cbi-input-select', style: 'width: 100%; font-size: 12.5px; font-weight: 650;' }, [
            E('option', { value: 'smart' }, [ txt('🧠 Thông minh (Tự phân tích SIM/WAN để Hybrid / Ghim / Gộp)') ]),
            E('option', { value: 'hybrid' }, [ txt('⚡ Hybrid: V2Ray đúng 1 đường SIM + Direct đi WAN + Game Ping thấp nhất') ]),
            E('option', { value: 'specific' }, [ txt('🎯 Chỉ chạy 1 Interface (Khóa cứng Proxy vào 1 đường)') ]),
            E('option', { value: 'multiwan' }, [ txt('🚀 Gộp Multi-WWAN (Mọi SIM/WAN chạy chung Proxy)') ]),
            E('option', { value: 'auto' }, [ txt('🤖 Tự động theo Gateway chính') ])
        ]);
        var ifaceSel = E('select', { class: 'cbi-input-select', style: 'width: 100%; font-size: 12.5px; font-weight: 600;' });
        var waySel = E('select', { class: 'cbi-input-select', style: 'width: 100%; font-size: 12.5px;' }, [
            E('option', { value: 'tproxy|global' }, [ txt('⚡ TPROXY Toàn Mạng (Khuyên dùng - Max tốc độ)') ]),
            E('option', { value: 'tproxy|chnroute' }, [ txt('🌐 TPROXY + Giữ IP nội địa') ]),
            E('option', { value: 'redirect|global' }, [ txt('🔒 Redirect TCP Toàn Mạng') ])
        ]);
        var infoText = E('div', { style: 'font-size: 12px; color: #475569; margin-top: 8px; line-height: 1.5;' }, [
            txt('Dán danh sách node → chọn chế độ đường đi → bấm 1 nút là tự nạp, chống xung đột AdShield/Offload/ECM & tối ưu Đa nhân CPU.')
        ]);

        var userTouched = false;
        var lastEngSig = '';
        var lastIfaceSig = '';

        function syncIfaceVisibility() {
            var m = modeSel.value;
            ifaceSel.style.display = (m === 'hybrid' || m === 'specific') ? 'block' : 'none';
        }
        modeSel.addEventListener('change', function() { userTouched = true; syncIfaceVisibility(); });
        ifaceSel.addEventListener('change', function() { userTouched = true; });
        engineSel.addEventListener('change', function() { userTouched = true; });
        syncIfaceVisibility();

        function syncEngines(engines, curEng) {
            var list = Array.isArray(engines) ? engines : [];
            var sig = list.map(function(e) { return e.id; }).join(',');
            if (sig === lastEngSig) {
                if (!userTouched && curEng && document.activeElement !== engineSel) engineSel.value = curEng;
                return;
            }
            lastEngSig = sig;
            var keep = userTouched ? engineSel.value : (curEng || 'auto');
            clearEl(engineSel);
            if (!list.length) {
                engineSel.appendChild(E('option', { value: 'auto' }, [ txt('⚪ Chưa cài PassWall/HomeProxy/Nikki') ]));
                return;
            }
            list.forEach(function(e) {
                engineSel.appendChild(E('option', { value: e.id }, [ txt('⚡ Đã nhận diện: ' + e.label) ]));
            });
            engineSel.value = keep || list[0].id;
        }

        function syncIfaceOptions(cands, curIface) {
            var list = Array.isArray(cands) ? cands : [];
            var sig = list.map(function(c) { return String(c.iface || '') + ':' + String(c.dev || '') + ':' + (c.tunnel_only ? 't' : 'd'); }).join(',');
            if (curIface && sig.indexOf(curIface + ':') === -1) sig += '|cur:' + curIface;
            if (sig === lastIfaceSig) {
                if (!userTouched && curIface && document.activeElement !== ifaceSel) ifaceSel.value = curIface;
                return;
            }
            lastIfaceSig = sig;
            var keep = userTouched ? ifaceSel.value : (curIface || ifaceSel.value || '');
            clearEl(ifaceSel);
            var seen = {};
            list.forEach(function(c) {
                var ifn = String(c.iface || '');
                if (!ifn || seen[ifn]) return;
                seen[ifn] = true;
                var tag = c.tunnel_only ? ' • SIM 0đ/Tunnel' : (c.wan_kind === '5g_modem' ? ' • 5G/4G' : ' • Direct');
                ifaceSel.appendChild(E('option', { value: ifn }, [
                    txt('🎯 V2Ray đi qua: ' + ifn + (c.dev ? (' (' + c.dev + ')') : '') + tag)
                ]));
            });
            if (keep && !seen[keep]) {
                ifaceSel.appendChild(E('option', { value: keep }, [ txt('🎯 V2Ray đi qua: ' + keep) ]));
            }
            if (!ifaceSel.options.length) {
                ifaceSel.appendChild(E('option', { value: 'duydoan_5g' }, [ txt('🎯 V2Ray đi qua: duydoan_5g') ]));
            }
            ifaceSel.value = (keep && seen[keep]) ? keep : ifaceSel.options[0].value;
        }

        function renderStatus(res) {
            if (!res || !res.success) return;
            syncEngines(res.engines || [], res.engine || '');
            if (!res.installed) {
                setText(statusPill, '⚪ ROM chưa cài app V2Ray');
                statusPill.style.background = '#f1f5f9'; statusPill.style.color = '#64748b';
                setText(infoText, 'Trình quay số tự ẩn/chờ khi ROM không tích hợp PassWall 2, PassWall, HomeProxy hoặc Nikki.');
                return;
            }
            syncIfaceOptions(res.wan_candidates || [], res.bind_iface || '');
            if (!userTouched && document.activeElement !== modeSel) {
                modeSel.value = res.bind_mode || 'smart';
                syncIfaceVisibility();
            }
            if (!userTouched && res.tcp_proxy_way && res.tcp_proxy_mode && document.activeElement !== waySel) {
                var wk = String(res.tcp_proxy_way) + '|' + String(res.tcp_proxy_mode === 'chnroute' ? 'chnroute' : 'global');
                if (wk === 'tproxy|global' || wk === 'tproxy|chnroute' || wk === 'redirect|global') waySel.value = wk;
            }
            if (res.enabled && res.running) {
                var rDesc = res.bind_mode === 'hybrid'
                    ? ('Hybrid: V2Ray ' + (res.bind_iface || res.bind_dev || '?') + ' + Direct + Game Ping thấp')
                    : (res.bind_mode === 'specific'
                        ? ('Ghim ' + (res.bind_iface || res.bind_dev || '?') + (res.bind_dev ? (' [' + res.bind_dev + ']') : ''))
                        : (res.bind_mode === 'multiwan' ? 'Gộp Multi-WWAN' : 'Tự động'));
                setText(statusPill, '🟢 ĐANG CHẠY (' + (res.engine || 'pw2').toUpperCase() + ') • ' + rDesc);
                statusPill.style.background = '#dcfce7'; statusPill.style.color = '#166534';
                setText(infoText, 'Node: ' + (res.remarks || res.node_id || 'Auto') + (res.nodes_count > 1 ? (' (' + res.nodes_count + ' node URLTest)') : (' (' + (res.address || '-') + ':' + (res.port || '-') + ')')) + '  •  Chế độ: ' + String(res.tcp_proxy_way || 'tproxy').toUpperCase() + '  •  Đã tự chống xung đột & trải tải 4 nhân RPS.');
            } else if (res.enabled) {
                setText(statusPill, '🟡 Đang bật (chờ khởi chạy)');
                statusPill.style.background = '#fef3c7'; statusPill.style.color = '#92400e';
            } else {
                setText(statusPill, '⚪ Đang Tắt (' + (res.engine || 'proxy').toUpperCase() + ' - Mặc định)');
                statusPill.style.background = '#f1f5f9'; statusPill.style.color = '#475569';
                setText(infoText, (res.address ? ('Đã lưu sẵn: ' + (res.remarks || res.node_id) + ' (' + res.address + ':' + res.port + '). ') : '') + 'AdShield / Offload / CleanDNS đang chạy ở trạng thái mặc định.');
            }
        }

        function refresh() {
            callPwStatus().then(renderStatus).catch(function() {});
        }

        var applyBtn = E('button', {
            class: 'btn',
            style: 'padding: 8px 16px; font-weight: 800; font-size: 13px; border-radius: 9px; border: none; cursor: pointer; background: #0f766e; color: #ffffff;',
            click: function() {
                var bm = modeSel.value || 'smart';
                var bif = (bm === 'hybrid' || bm === 'specific') ? (ifaceSel.value || '') : '';
                var wv = String(waySel.value || 'tproxy|global').split('|');
                var eng = engineSel.value || 'auto';
                applyBtn.disabled = true;
                setText(applyBtn, '⏳ Đang nạp Node & Tối ưu...');
                callPwQuickSetup(uriInput.value.trim(), bm, bif, wv[1] || 'global', wv[0] || 'tproxy', eng).then(function(r) {
                    applyBtn.disabled = false;
                    setText(applyBtn, '🚀 Nạp List Node, Tối Ưu & Chạy Ngay');
                    var ok = !!(r && r.success);
                    ui.addNotification(null, E('p', {}, [ txt((r && r.message) || (ok ? 'Đã kích hoạt!' : 'Thất bại!')) ]), ok ? 'info' : 'danger');
                    if (ok) {
                        userTouched = false;
                        uriInput.value = '';
                        setTimeout(function() { refresh(); onActionDone(); }, 900);
                    }
                }).catch(function(e) {
                    applyBtn.disabled = false;
                    setText(applyBtn, '🚀 Nạp List Node, Tối Ưu & Chạy Ngay');
                    ui.addNotification(null, E('p', {}, [ txt('Lỗi cấu hình Proxy: ' + (e && e.message || e)) ]), 'danger');
                });
            }
        }, [ txt('🚀 Nạp List Node, Tối Ưu & Chạy Ngay') ]);

        var stopBtn = E('button', {
            class: 'btn',
            style: 'padding: 8px 14px; font-weight: 750; font-size: 12.5px; border-radius: 9px; border: 1.5px solid #dc2626; cursor: pointer; background: #fef2f2; color: #b91c1c;',
            click: function() {
                stopBtn.disabled = true;
                setText(stopBtn, '⏳ Đang khôi phục...');
                callPwAction('stop', engineSel.value || 'auto').then(function(r) {
                    stopBtn.disabled = false;
                    setText(stopBtn, '⏹ Tắt & Trả Mặc Định');
                    var ok = !!(r && r.success);
                    ui.addNotification(null, E('p', {}, [ txt((r && r.message) || 'Đã tắt Proxy!') ]), ok ? 'info' : 'danger');
                    if (ok) setTimeout(function() { refresh(); onActionDone(); }, 900);
                }).catch(function() {
                    stopBtn.disabled = false;
                    setText(stopBtn, '⏹ Tắt & Trả Mặc Định');
                });
            }
        }, [ txt('⏹ Tắt & Trả Mặc Định') ]);

        var card = E('div', { style: 'background: #ffffff; border: 1.5px solid #cbd5e1; border-radius: 12px; padding: 14px 16px; margin-bottom: 16px;' }, [
            E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px; margin-bottom: 10px;' }, [
                E('div', {}, [
                    E('div', { style: 'font-size: 14.5px; font-weight: 850; color: #0f172a;' }, [ txt('🛡️ Auto-Proxy Hub (PassWall 2 / PassWall / HomeProxy / Nikki • Đa Node & Hybrid)') ]),
                    E('div', { style: 'font-size: 12px; color: #64748b; margin-top: 2px;' }, [ txt('Tự nhận diện App trên ROM, nhập cả danh sách Node, giữ Game/Bank đi WAN Ping thấp nhất & hoàn nguyên 100% khi tắt.') ])
                ]),
                statusPill
            ]),
            E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 8px; margin-bottom: 10px;' }, [
                E('div', { style: 'grid-column: 1 / -1;' }, [ uriInput ]),
                engineSel,
                modeSel,
                ifaceSel,
                waySel
            ]),
            E('div', { style: 'display: flex; flex-wrap: wrap; gap: 8px; align-items: center;' }, [ applyBtn, stopBtn ]),
            infoText
        ]);

        card._refresh = refresh;
        return card;
    }
});
