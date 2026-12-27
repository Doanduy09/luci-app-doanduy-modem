// [VERIFIED-GOLDEN] Shared Auto-Proxy Hub Component (PassWall2 / PassWall / HomeProxy / Nikki + Batch Nodes + Hybrid Binder)
'use strict';
'require baseclass';
'require rpc';
'require ui';

var callPwStatus     = rpc.declare({ object: 'doanduy.mwan', method: 'pwStatus', expect: {} });
var callPwQuickSetup = rpc.declare({ object: 'doanduy.mwan', method: 'pwQuickSetup', params: ['uri', 'bind_mode', 'bind_iface', 'proxy_mode', 'tcp_proxy_way', 'engine'], expect: {} });
var callPwAction     = rpc.declare({ object: 'doanduy.mwan', method: 'pwAction', params: ['action', 'engine', 'node_id'], expect: {} });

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

        var ENGINE_NAMES = { passwall2: 'PassWall 2', passwall: 'PassWall', homeproxy: 'HomeProxy', nikki: 'Nikki' };
        var currentStatus = { installed: false, enabled: false, engine: '' };
        var statusPill = E('span', { style: 'font-size: 11.5px; font-weight: 800; padding: 3px 10px; border-radius: 999px; background: #f1f5f9; color: #475569;' }, [ txt('⚪ Đang dò Proxy...') ]);
        var toggleBtn = E('button', {
            type: 'button',
            class: 'btn',
            style: 'display: none; padding: 4px 12px; font-size: 12px; font-weight: 800; border-radius: 999px; border: 1.5px solid #0f766e; background: #0f766e; color: #ffffff; cursor: pointer;',
            click: function() {
                if (isMutating || !currentStatus.installed) return;
                var eng = engineSel.value || currentStatus.engine || 'auto';
                var engName = ENGINE_NAMES[eng] || ENGINE_NAMES[currentStatus.engine] || 'Proxy';
                if (currentStatus.enabled) {
                    setControlsBusy(true);
                    setText(toggleBtn, '⏳ Đang tắt...');
                    callPwAction('stop', eng, '').then(function(r) {
                        setControlsBusy(false);
                        var ok = !!(r && r.success);
                        ui.addNotification(null, E('p', {}, [ txt((r && r.message) || ('Đã tắt ' + engName + '!')) ]), ok ? 'info' : 'danger');
                        setTimeout(function() { refresh(); onActionDone(); }, 700);
                    }).catch(function(e) {
                        setControlsBusy(false);
                        ui.addNotification(null, E('p', {}, [ txt('Lỗi tắt ' + engName + ': ' + (e && e.message || e)) ]), 'danger');
                        refresh();
                    });
                } else if (uriInput.value.trim()) {
                    applyBtn.click();
                } else {
                    setControlsBusy(true);
                    setText(toggleBtn, '⏳ Đang bật...');
                    callPwAction('start', eng, '').then(function(r) {
                        setControlsBusy(false);
                        var ok = !!(r && r.success);
                        ui.addNotification(null, E('p', {}, [ txt((r && r.message) || (ok ? ('Đã bật ' + engName + '!') : 'Không thể bật!')) ]), ok ? 'info' : 'danger');
                        setTimeout(function() { refresh(); onActionDone(); }, 700);
                    }).catch(function(e) {
                        setControlsBusy(false);
                        ui.addNotification(null, E('p', {}, [ txt('Lỗi bật ' + engName + ': ' + (e && e.message || e)) ]), 'danger');
                        refresh();
                    });
                }
            }
        }, [ txt('▶ Bật PassWall 2') ]);
        var engineSel = E('select', { class: 'cbi-input-select', style: 'width: 100%; font-size: 12.5px; font-weight: 700;' }, [
            E('option', { value: 'auto' }, [ txt('🤖 Tự nhận diện App Proxy trong ROM') ])
        ]);
        var uriInput = E('textarea', {
            rows: '3',
            class: 'cbi-input-textarea',
            style: 'width: 100%; font-family: monospace; font-size: 11.5px; resize: vertical; line-height: 1.4;',
            placeholder: 'Dán 1 hoặc nhiều dòng Node (vless://, vmess://, trojan://, ss://, hy2://, tuic:// hoặc link sub)... Hệ thống giữ nguyên các Node đã nạp & chỉ thêm Node mới.'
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

        var nodesBox = E('div', { style: 'margin-top: 10px;' });

        var dirty = { engine: false, mode: false, iface: false, way: false };
        var isMutating = false;
        var lastEngSig = '';
        var lastIfaceSig = '';

        function syncIfaceVisibility() {
            var m = modeSel.value;
            ifaceSel.style.display = (m === 'hybrid' || m === 'specific') ? 'block' : 'none';
        }
        modeSel.addEventListener('change', function() { dirty.mode = true; syncIfaceVisibility(); });
        ifaceSel.addEventListener('change', function() { dirty.iface = true; });
        engineSel.addEventListener('change', function() { dirty.engine = true; });
        waySel.addEventListener('change', function() { dirty.way = true; });
        syncIfaceVisibility();

        function syncEngines(engines, curEng) {
            var list = Array.isArray(engines) ? engines : [];
            var sig = list.map(function(e) { return e.id; }).join(',');
            if (sig === lastEngSig) {
                if (!dirty.engine && curEng && document.activeElement !== engineSel) engineSel.value = curEng;
                return;
            }
            lastEngSig = sig;
            var keep = dirty.engine ? engineSel.value : (curEng || 'auto');
            clearEl(engineSel);
            if (!list.length) {
                engineSel.appendChild(E('option', { value: 'auto' }, [ txt('⚪ Chưa cài PassWall/HomeProxy/Nikki') ]));
                return;
            }
            var hasKeep = false;
            list.forEach(function(e) {
                if (e.id === keep) hasKeep = true;
                engineSel.appendChild(E('option', { value: e.id }, [ txt('⚡ Đã nhận diện: ' + e.label) ]));
            });
            engineSel.value = hasKeep ? keep : list[0].id;
            if (!hasKeep) dirty.engine = false;
        }

        function syncIfaceOptions(cands, curIface) {
            var list = Array.isArray(cands) ? cands : [];
            var sig = list.map(function(c) { return String(c.iface || '') + ':' + String(c.dev || '') + ':' + (c.tunnel_only ? 't' : 'd'); }).join(',');
            if (curIface && sig.indexOf(curIface + ':') === -1) sig += '|cur:' + curIface;
            if (sig === lastIfaceSig) {
                if (!dirty.iface && curIface && document.activeElement !== ifaceSel) ifaceSel.value = curIface;
                return;
            }
            lastIfaceSig = sig;
            var keep = dirty.iface ? ifaceSel.value : (curIface || ifaceSel.value || '');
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
                ifaceSel.appendChild(E('option', { value: keep }, [ txt('🎯 V2Ray đi qua: ' + keep + ' (tạm ẩn/rớt)') ]));
                seen[keep] = true;
            }
            if (!ifaceSel.options.length) {
                ifaceSel.appendChild(E('option', { value: 'duydoan_5g' }, [ txt('🎯 V2Ray đi qua: duydoan_5g') ]));
            }
            ifaceSel.value = (keep && seen[keep]) ? keep : ifaceSel.options[0].value;
        }

        var probeMap = {};

        function setControlsBusy(busy) {
            isMutating = !!busy;
            toggleBtn.disabled = isMutating;
            applyBtn.disabled = isMutating;
            stopBtn.disabled = isMutating;
            pingNodesBtn.disabled = isMutating;
            clearBtn.disabled = isMutating;
            var btns = nodesBox.querySelectorAll('button');
            for (var i = 0; i < btns.length; i++) btns[i].disabled = isMutating;
        }

        function runNodeAction(act, nodeId, label, targetEng) {
            if (isMutating) return;
            setControlsBusy(true);
            setText(infoText, '⏳ ' + label + '...');
            callPwAction(act, targetEng || engineSel.value || 'auto', nodeId || '').then(function(r) {
                setControlsBusy(false);
                var ok = !!(r && r.success);
                ui.addNotification(null, E('p', {}, [ txt((r && r.message) || (ok ? 'Xong!' : 'Thất bại!')) ]), ok ? 'info' : 'danger');
                setTimeout(function() { refresh(); onActionDone(); }, 600);
            }).catch(function(e) {
                setControlsBusy(false);
                ui.addNotification(null, E('p', {}, [ txt('Lỗi thao tác Node: ' + (e && e.message || e)) ]), 'danger');
                refresh();
            });
        }

        function renderNodesList(res) {
            clearEl(nodesBox);
            var list = Array.isArray(res.nodes) ? res.nodes : [];
            if (!list.length) return;
            var rowEng = res.engine || currentStatus.engine || engineSel.value || 'auto';
            var isUrlTest = (res.node_id === 'dd_vless_urltest');
            var hdr = E('div', { style: 'font-size: 11.5px; font-weight: 800; color: #334155; margin-bottom: 6px; display: flex; justify-content: space-between; align-items: center;' }, [
                txt('📋 Danh sách Node đang lưu (' + list.length + ') — Thêm mới sẽ giữ nguyên danh sách này:')
            ]);
            nodesBox.appendChild(hdr);
            var wrap = E('div', { style: 'display: flex; flex-direction: column; gap: 6px;' });
            list.forEach(function(n) {
                var activeMark = n.pinned ? '🟢 Đang ghim' : (isUrlTest ? '⚡ URLTest Auto' : '⚪ Dự phòng');
                var pr = probeMap[n.id];
                var probeTxt = pr ? (pr.status === 'ok' ? (' • 🟢 ~' + pr.ms + 'ms TCP') : ' • 🟡 Chưa kết nối TCP') : '';
                var row = E('div', {
                    style: 'display: flex; justify-content: space-between; align-items: center; gap: 8px; flex-wrap: wrap; padding: 7px 10px; border-radius: 8px; border: 1px solid ' + (n.active ? '#86efac' : '#e2e8f0') + '; background: ' + (n.active ? '#f0fdf4' : '#f8fafc') + ';'
                }, [
                    E('div', { style: 'font-size: 11.5px; color: #0f172a; min-width: 180px;' }, [
                        E('strong', {}, [ txt(n.remarks || n.id) ]),
                        txt(' • ' + String(n.protocol || '').toUpperCase() + ' (' + (n.address || '-') + ':' + (n.port || '-') + ') • ' + activeMark + probeTxt)
                    ]),
                    E('div', { style: 'display: flex; gap: 6px;' }, [
                        E('button', {
                            class: 'btn',
                            disabled: isMutating || !!n.pinned,
                            style: 'padding: 3px 9px; font-size: 11px; font-weight: 700; border-radius: 6px; border: 1px solid #0f766e; background: ' + (n.pinned ? '#ccfbf1' : '#ffffff') + '; color: #0f766e; cursor: pointer;',
                            click: function() { runNodeAction('select_node', n.id, 'Đang chuyển sang ' + (n.remarks || n.id), rowEng); }
                        }, [ txt(n.pinned ? 'Đang chạy' : 'Chọn chạy') ]),
                        E('button', {
                            class: 'btn',
                            disabled: isMutating,
                            style: 'padding: 3px 9px; font-size: 11px; font-weight: 700; border-radius: 6px; border: 1px solid #ef4444; background: #fef2f2; color: #b91c1c; cursor: pointer;',
                            click: function() { runNodeAction('delete_node', n.id, 'Đang xóa node ' + (n.remarks || n.id), rowEng); }
                        }, [ txt('Xóa') ])
                    ])
                ]);
                wrap.appendChild(row);
            });
            nodesBox.appendChild(wrap);
        }

        function renderStatus(res) {
            if (!res || !res.success) return;
            currentStatus = { installed: !!res.installed, enabled: !!res.enabled, engine: res.engine || '' };
            syncEngines(res.engines || [], res.engine || '');
            if (!res.installed) {
                toggleBtn.style.display = 'none';
                setText(statusPill, '⚪ ROM chưa cài app V2Ray');
                statusPill.style.background = '#f1f5f9'; statusPill.style.color = '#64748b';
                setText(infoText, 'Trình quay số tự ẩn/chờ khi ROM không tích hợp PassWall 2, PassWall, HomeProxy hoặc Nikki.');
                clearEl(nodesBox);
                return;
            }
            var engName = ENGINE_NAMES[res.engine] || 'Proxy';
            toggleBtn.style.display = 'inline-flex';
            if (res.enabled) {
                setText(toggleBtn, '⏻ Tắt ' + engName);
                toggleBtn.style.background = '#fef2f2';
                toggleBtn.style.color = '#b91c1c';
                toggleBtn.style.borderColor = '#dc2626';
            } else {
                setText(toggleBtn, '▶ Bật ' + engName);
                toggleBtn.style.background = '#0f766e';
                toggleBtn.style.color = '#ffffff';
                toggleBtn.style.borderColor = '#0f766e';
            }
            syncIfaceOptions(res.wan_candidates || [], res.bind_iface || '');
            if (!dirty.mode && document.activeElement !== modeSel) {
                modeSel.value = res.bind_mode || 'smart';
                syncIfaceVisibility();
            }
            if (!dirty.way && res.tcp_proxy_way && res.tcp_proxy_mode && document.activeElement !== waySel) {
                var wk = String(res.tcp_proxy_way) + '|' + String(res.tcp_proxy_mode === 'chnroute' ? 'chnroute' : 'global');
                if (wk === 'tproxy|global' || wk === 'tproxy|chnroute' || wk === 'redirect|global') waySel.value = wk;
            }
            renderNodesList(res);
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
                if (isMutating) return;
                var bm = modeSel.value || 'smart';
                var bif = (bm === 'hybrid' || bm === 'specific') ? (ifaceSel.value || '') : '';
                var wv = String(waySel.value || 'tproxy|global').split('|');
                var eng = engineSel.value || 'auto';
                setControlsBusy(true);
                setText(applyBtn, '⏳ Đang thêm Node & Tối ưu...');
                callPwQuickSetup(uriInput.value.trim(), bm, bif, wv[1] || 'global', wv[0] || 'tproxy', eng).then(function(r) {
                    setControlsBusy(false);
                    setText(applyBtn, '🚀 Thêm / Áp Dụng & Chạy Ngay');
                    var ok = !!(r && r.success);
                    ui.addNotification(null, E('p', {}, [ txt((r && r.message) || (ok ? 'Đã kích hoạt!' : 'Thất bại!')) ]), ok ? 'info' : 'danger');
                    if (ok) {
                        dirty.engine = dirty.mode = dirty.iface = dirty.way = false;
                        uriInput.value = '';
                        setTimeout(function() { refresh(); onActionDone(); }, 900);
                    }
                }).catch(function(e) {
                    setControlsBusy(false);
                    setText(applyBtn, '🚀 Thêm / Áp Dụng & Chạy Ngay');
                    ui.addNotification(null, E('p', {}, [ txt('Lỗi cấu hình Proxy: ' + (e && e.message || e)) ]), 'danger');
                });
            }
        }, [ txt('🚀 Thêm / Áp Dụng & Chạy Ngay') ]);

        var stopBtn = E('button', {
            class: 'btn',
            style: 'padding: 8px 14px; font-weight: 750; font-size: 12.5px; border-radius: 9px; border: 1.5px solid #dc2626; cursor: pointer; background: #fef2f2; color: #b91c1c;',
            click: function() {
                if (isMutating) return;
                setControlsBusy(true);
                setText(stopBtn, '⏳ Đang khôi phục...');
                callPwAction('stop', engineSel.value || 'auto', '').then(function(r) {
                    setControlsBusy(false);
                    setText(stopBtn, '⏹ Tắt & Trả Mặc Định');
                    var ok = !!(r && r.success);
                    ui.addNotification(null, E('p', {}, [ txt((r && r.message) || 'Đã tắt Proxy!') ]), ok ? 'info' : 'danger');
                    if (ok) setTimeout(function() { refresh(); onActionDone(); }, 900);
                }).catch(function(e) {
                    setControlsBusy(false);
                    setText(stopBtn, '⏹ Tắt & Trả Mặc Định');
                    ui.addNotification(null, E('p', {}, [ txt('Lỗi tắt Proxy: ' + (e && e.message || e)) ]), 'danger');
                });
            }
        }, [ txt('⏹ Tắt & Trả Mặc Định') ]);

        var pingNodesBtn = E('button', {
            class: 'btn',
            style: 'padding: 8px 12px; font-weight: 700; font-size: 12px; border-radius: 9px; border: 1px solid #93c5fd; cursor: pointer; background: #eff6ff; color: #1e40af;',
            click: function() {
                if (isMutating) return;
                setControlsBusy(true);
                setText(pingNodesBtn, '⏳ Đang đo TCP...');
                callPwAction('ping_nodes', engineSel.value || 'auto', '').then(function(r) {
                    setControlsBusy(false);
                    setText(pingNodesBtn, '📶 Đo TCP tới Node');
                    if (r && r.success && Array.isArray(r.results)) {
                        probeMap = {};
                        r.results.forEach(function(item) { probeMap[item.id] = item; });
                        refresh();
                    }
                    ui.addNotification(null, E('p', {}, [ txt((r && r.message) || 'Đã đo TCP xong!') ]), (r && r.success) ? 'info' : 'danger');
                }).catch(function(e) {
                    setControlsBusy(false);
                    setText(pingNodesBtn, '📶 Đo TCP tới Node');
                    ui.addNotification(null, E('p', {}, [ txt('Lỗi đo TCP tới Node: ' + (e && e.message || e)) ]), 'danger');
                });
            }
        }, [ txt('📶 Đo TCP tới Node') ]);

        var clearBtn = E('button', {
            class: 'btn',
            style: 'padding: 8px 12px; font-weight: 700; font-size: 12px; border-radius: 9px; border: 1px solid #cbd5e1; cursor: pointer; background: #f8fafc; color: #475569;',
            click: function() { runNodeAction('clear', '', 'Đang xóa tất cả Node'); }
        }, [ txt('🗑️ Xóa Hết Node') ]);

        var card = E('div', { style: 'background: #ffffff; border: 1.5px solid #cbd5e1; border-radius: 12px; padding: 14px 16px; margin-bottom: 16px;' }, [
            E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px; margin-bottom: 10px;' }, [
                E('div', {}, [
                    E('div', { style: 'font-size: 14.5px; font-weight: 850; color: #0f172a;' }, [ txt('🛡️ Auto-Proxy Hub (PassWall 2 / PassWall / HomeProxy / Nikki • Đa Node & Hybrid)') ]),
                    E('div', { style: 'font-size: 12px; color: #64748b; margin-top: 2px;' }, [ txt('Tự nhận diện App trên ROM, thêm node không mất node cũ, giữ Game/Bank đi WAN Ping thấp nhất & hoàn nguyên 100% khi tắt.') ])
                ]),
                E('div', { style: 'display: flex; align-items: center; gap: 8px; flex-wrap: wrap;' }, [ toggleBtn, statusPill ])
            ]),
            E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 8px; margin-bottom: 10px;' }, [
                E('div', { style: 'grid-column: 1 / -1;' }, [ uriInput ]),
                engineSel,
                modeSel,
                ifaceSel,
                waySel
            ]),
            E('div', { style: 'display: flex; flex-wrap: wrap; gap: 8px; align-items: center;' }, [ applyBtn, stopBtn, pingNodesBtn, clearBtn ]),
            infoText,
            nodesBox
        ]);

        card._refresh = refresh;
        return card;
    }
});
