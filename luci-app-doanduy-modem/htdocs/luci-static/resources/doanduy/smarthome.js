// [VERIFIED-GOLDEN: part4-luci-smarthome-ui-v250 | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
// Scenario 06 (SmartHome) — Main Dashboard: Adaptive Device Cards, Unlimited Actions & Controller Status Strip
'use strict';
'require baseclass';
'require rpc';
'require ui';
'require doanduy.smarthome_modal as shModal';

var callSHStatus    = rpc.declare({ object: 'doanduy.smarthome', method: 'status', expect: { } });
var callSHSaveCtrl  = rpc.declare({ object: 'doanduy.smarthome', method: 'saveController', params: ['id', 'kind', 'name', 'room', 'ip', 'mac', 'device_id', 'local_key', 'control_type'], expect: { } });
var callSHRmCtrl    = rpc.declare({ object: 'doanduy.smarthome', method: 'removeController', params: ['id'], expect: { } });
var callSHRemove    = rpc.declare({ object: 'doanduy.smarthome', method: 'removeDevice', params: ['id'], expect: { } });
var callSHUpdate    = rpc.declare({ object: 'doanduy.smarthome', method: 'updateDevice', params: ['id', 'name', 'room', 'category', 'category_label', 'aliases'], expect: { } });
var callSHSaveAct   = rpc.declare({ object: 'doanduy.smarthome', method: 'saveDeviceAction', params: ['id', 'action_id', 'label', 'icon', 'kind', 'url', 'body', 'ip', 'port', 'payload', 'dp', 'dp_val', 'style'], expect: { } });
var callSHRmAct     = rpc.declare({ object: 'doanduy.smarthome', method: 'removeDeviceAction', params: ['id', 'action_id'], expect: { } });
var callSHControl   = rpc.declare({ object: 'doanduy.smarthome', method: 'controlDevice', params: ['id', 'op', 'value', 'button', 'dry_run'], expect: { } });
var callSHLearn     = rpc.declare({ object: 'doanduy.smarthome', method: 'learnButton', params: ['id', 'button', 'label'], expect: { } });
var callSHScanLan   = rpc.declare({ object: 'doanduy.smarthome', method: 'scanLanSmartDevices', expect: { } });

var catIcon          = function(c) { return shModal.catIcon(c); };
var mkBtn            = function(l, s, fn) { return shModal.mkBtn(l, s, fn); };
var fmtAgo           = function(s) { return shModal.fmtAgo(s); };
var createActionForm = function(ip, onAdd, onCancel, draft) { return shModal.createActionForm(ip, onAdd, onCancel, draft); };

return baseclass.extend({
    renderPane: function() {
        var state = {
            controllers: [],
            devices: [],
            lan_tvs: [],
            rooms: [],
            voice_hub: null,
            roomFilter: 'all',
            cat: 'all',
            includeOnline: true,
            searchTimer: null,
            learnDevices: {},
            editActionDev: {},
            editDevId: null,
            pollSeq: 0,
            mutGen: 0,
            ctrlGenByDev: {},
            scanGen: 0,
            showCtrlsPanel: false,
            modalTab: 'auto',
            autoDraft: null,
            autoScanItems: []
        };

        var modalMgr = null;
        function openAddModal(tabKey, triggerAutoScan, presetItem) {
            if (modalMgr) modalMgr.open(tabKey, triggerAutoScan, presetItem);
        }

        // 1. HEADER TOOLBAR + ROOM PILLS (Front & Center)
        // =========================================================================
        var roomBar = E('div', { style: 'display: flex; gap: 6px; flex-wrap: wrap; align-items: center;' });
        var addCtaBtn = mkBtn('➕ Thêm Thiết Bị', 'background: #2563eb; color: #ffffff; border-color: #2563eb; padding: 8px 15px; font-size: 13px;', function() {
            openAddModal('auto', false);
        });
        var autoScanBtn = mkBtn('🔍 Quét Tự Động LAN', 'background: #ecfdf5; color: #047857; border-color: #86efac; padding: 8px 13px; font-size: 12.5px;', function() {
            openAddModal('auto', true);
        });
        var toggleCtrlsBtn = mkBtn('📡 Bộ Điều Khiển', 'background: #eff6ff; color: #1d4ed8; border-color: #bfdbfe;', function() {
            state.showCtrlsPanel = !state.showCtrlsPanel;
            ctrlManagerBox.style.display = state.showCtrlsPanel ? 'block' : 'none';
        });

        var headerBar = E('div', {
            style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 10px; padding-bottom: 12px; border-bottom: 1px solid #e2e8f0; margin-bottom: 12px;'
        }, [
            E('div', {}, [
                E('h3', { style: 'margin: 0; font-size: 18px; font-weight: 850; color: #0f172a;' }, '🏠 Thiết Bị Điều Khiển Nhà'),
                E('div', { style: 'font-size: 12px; color: #64748b; margin-top: 2px;' }, 'Tự nhận diện qua IP • Điều khiển không giới hạn Đèn, Ổ cắm, Chống trộm, Camera, Cảm biến, Rèm, Máy lạnh, TV & Voice ESP32')
            ]),
            E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap; align-items: center;' }, [
                addCtaBtn,
                autoScanBtn,
                toggleCtrlsBtn,
                mkBtn('🔄 Làm mới', '', function() { refreshStatus(); })
            ])
        ]);

        // =========================================================================
        // 2. CONNECTED HOME DEVICES GRID (Main First-Read Area — Zero Scroll!)
        // =========================================================================
        var devicesGrid = E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(305px, 1fr)); gap: 12px; margin-top: 10px;' });

        function bumpDevGen(devId) {
            var next = (state.ctrlGenByDev[devId] || 0) + 1;
            state.ctrlGenByDev[devId] = next;
            return next;
        }

        function sendCtrl(devId, op, val, btnId) {
            state.mutGen++;
            var myDevGen = bumpDevGen(devId);
            callSHControl(devId, op || '', val || '', btnId || '', false).then(function(res) {
                if (state.ctrlGenByDev[devId] !== myDevGen) return;
                state.mutGen++;
                if (res && res.device) {
                    for (var i = 0; i < state.devices.length; i++) {
                        if (state.devices[i].id === devId) { state.devices[i] = res.device; break; }
                    }
                    if (!state.editDevId && !hasOpenActionDraft()) renderDeviceCards();
                }
                if (res && res.message) {
                    ui.addNotification(null, E('p', [res.message]), res.ok ? 'info' : 'warning');
                }
            }).catch(function(err) {
                if (state.ctrlGenByDev[devId] !== myDevGen) return;
                ui.addNotification(null, E('p', ['❌ Lỗi điều khiển: ' + err]), 'error');
            });
        }

        function findCtrlName(cid) {
            for (var i = 0; i < state.controllers.length; i++) {
                if (state.controllers[i].id === cid) return state.controllers[i].name;
            }
            return 'S06 Pro';
        }

        function renderRoomPills() {
            roomBar.innerHTML = '';
            var list = ['all'].concat(state.rooms || []);
            list.forEach(function(rm) {
                var act = (state.roomFilter === rm);
                roomBar.appendChild(mkBtn(rm === 'all' ? '🏡 Tất cả phòng' : ('📍 ' + rm),
                    'font-size: 12px; padding: 5px 11px; border-radius: 999px;' + (act ? 'background: #0f172a; color: #fff; border-color: #0f172a;' : 'background: #ffffff; color: #334155;'),
                    function() { state.roomFilter = rm; renderRoomPills(); renderDeviceCards(); }
                ));
            });
        }

        function renderDeviceCards() {
            devicesGrid.innerHTML = '';
            var visible = (state.devices || []).filter(function(d) {
                return state.roomFilter === 'all' || (d.room || '') === state.roomFilter;
            });
            if (visible.length === 0) {
                devicesGrid.appendChild(E('div', {
                    style: 'grid-column: 1 / -1; padding: 26px; text-align: center; background: #ffffff; border: 1.5px dashed #cbd5e1; border-radius: 10px; color: #475569;'
                }, [
                    E('div', { style: 'font-size: 14px; font-weight: 700; margin-bottom: 8px;' }, 'Chưa có thiết bị nào trong mục này.'),
                    mkBtn('➕ Thêm Thiết Bị Ngay', 'background: #2563eb; color: #fff; border-color: #2563eb;', function() { openAddModal('auto', false); })
                ]));
                return;
            }

            visible.forEach(function(dev) {
                var drv = dev.driver || (dev.type === 'ac' ? 'tuya_ir_ac' : 'tuya_ir_remote');
                var catMeta = dev.category_label ? (dev.category_label + ' • ') : '';
                var subMeta = (dev.room || 'Nhà') + ' • ' + catMeta + (dev.brand_label || dev.brand || drv);
                if (dev.ip) subMeta += ' • ' + dev.ip;
                if (drv === 'tuya_ir_ac' || drv === 'tuya_ir_remote' || drv === 'custom_ir') {
                    subMeta += ' • qua ' + findCtrlName(dev.controller_id || 's06_default');
                }

                var aliasText = (Array.isArray(dev.aliases) && dev.aliases.length > 0) ? (' • 🎙️ ' + dev.aliases.join(', ')) : '';
                var isEditingDev = (state.editDevId === dev.id);
                var cardHeader = E('div', { style: 'display: flex; justify-content: space-between; align-items: flex-start; gap: 8px; border-bottom: 1px solid #f1f5f9; padding-bottom: 8px; margin-bottom: 10px;' }, [
                    E('div', {}, [
                        E('div', { style: 'font-weight: 800; font-size: 14.5px; color: #0f172a;' }, [catIcon(dev.category) + ' ' + dev.name]),
                        E('div', { style: 'font-size: 11.5px; color: #64748b;' }, [subMeta + aliasText])
                    ]),
                    E('div', { style: 'display: flex; gap: 5px; flex-shrink: 0;' }, [
                        mkBtn(isEditingDev ? '✖️' : '✏️ Sửa', 'font-size: 11px; padding: 3px 8px; color: #1d4ed8; border-color: #bfdbfe; background: #eff6ff;', function() {
                            state.mutGen++;
                            state.editDevId = isEditingDev ? null : dev.id;
                            renderDeviceCards();
                        }),
                        mkBtn('🗑️', 'font-size: 11px; padding: 3px 8px; color: #dc2626; border-color: #fecaca; background: #fef2f2;', function() {
                            if (!confirm('Xóa thiết bị "' + dev.name + '"?')) return;
                            state.mutGen++;
                            var rmGen = bumpDevGen(dev.id);
                            callSHRemove(dev.id).then(function(r) {
                                if (state.ctrlGenByDev[dev.id] !== rmGen) return;
                                state.mutGen++;
                                if (r && r.ok) {
                                    if (state.editActionDev) delete state.editActionDev[dev.id];
                                    if (state.editDevId === dev.id) state.editDevId = null;
                                }
                                if (r && Array.isArray(r.devices)) state.devices = r.devices;
                                renderDeviceCards();
                            });
                        })
                    ])
                ]);

                var bodyNodes = [];
                if (isEditingDev) {
                    var edName = E('input', { type: 'text', class: 'cbi-input-text', value: dev.name || '', placeholder: 'VD: Quạt phòng khách', style: 'width: 100%; font-size: 12.5px; padding: 6px 8px;' });
                    var edRoom = E('input', { type: 'text', class: 'cbi-input-text', value: dev.room || '', placeholder: 'VD: Phòng khách', style: 'width: 100%; font-size: 12.5px; padding: 6px 8px;' });
                    var catOpts = [
                        ['fan', '🌀 Quạt (Điều khiển: bật/tắt quạt)'],
                        ['light', '💡 Đèn (Điều khiển: bật/tắt đèn)'],
                        ['plug', '🔌 Ổ cắm / Công tắc'],
                        ['ac', '❄️ Máy lạnh'],
                        ['tv', '📺 Tivi'],
                        ['curtain', '🪟 Rèm cửa'],
                        ['security', '🚨 Chống trộm'],
                        ['camera', '📹 Camera'],
                        ['audio', '🔊 Loa'],
                        ['custom', '🎛️ Tùy chỉnh (Custom IR)'],
                        ['other', '📦 Thiết bị khác']
                    ];
                    var curCat = (dev.category && String(dev.category).trim()) ? String(dev.category).trim() : 'other';
                    if (!catOpts.some(function(o) { return o[0] === curCat; })) {
                        catOpts.push([curCat, '📦 ' + curCat]);
                    }
                    var edCat = E('select', { class: 'cbi-input-select', style: 'width: 100%; font-size: 12.5px; padding: 6px 8px;' }, catOpts.map(function(o) {
                        var attrs = { value: o[0] };
                        if (curCat === o[0]) attrs.selected = 'selected';
                        return E('option', attrs, [ o[1] ]);
                    }));
                    edCat.value = curCat;
                    var edAliases = E('input', {
                        type: 'text', class: 'cbi-input-text',
                        value: Array.isArray(dev.aliases) ? dev.aliases.join(', ') : '',
                        placeholder: 'Tên gọi thêm (cách nhau dấu phẩy): quạt, ổ cắm 188',
                        style: 'width: 100%; font-size: 12.5px; padding: 6px 8px;'
                    });
                    bodyNodes.push(E('div', { style: 'background: #eff6ff; border: 1px solid #bfdbfe; border-radius: 8px; padding: 10px; margin-bottom: 10px;' }, [
                        E('div', { style: 'display: grid; grid-template-columns: 1fr 1fr; gap: 8px;' }, [
                            E('div', {}, [ E('div', { style: 'font-size: 11px; font-weight: 700; color: #1e3a8a; margin-bottom: 3px;' }, 'Tên thiết bị'), edName ]),
                            E('div', {}, [ E('div', { style: 'font-size: 11px; font-weight: 700; color: #1e3a8a; margin-bottom: 3px;' }, 'Phòng'), edRoom ])
                        ]),
                        E('div', { style: 'margin-top: 7px;' }, [ E('div', { style: 'font-size: 11px; font-weight: 700; color: #1e3a8a; margin-bottom: 3px;' }, 'Loại để loa nhận lệnh giọng nói'), edCat ]),
                        E('div', { style: 'margin-top: 7px;' }, [ E('div', { style: 'font-size: 11px; font-weight: 700; color: #1e3a8a; margin-bottom: 3px;' }, 'Tên gọi thêm bằng giọng nói (cách nhau dấu phẩy)'), edAliases ]),
                        E('div', { style: 'display: flex; gap: 6px; margin-top: 9px;' }, [
                            mkBtn('💾 Lưu & Đồng bộ Loa/Hub', 'background: #2563eb; color: #fff; border-color: #2563eb; font-size: 12px; padding: 6px 11px;', function() {
                                var nm = edName.value.trim();
                                if (!nm) { ui.addNotification(null, E('p', 'Nhập tên thiết bị trước khi lưu!'), 'warning'); return; }
                                state.mutGen++;
                                callSHUpdate(dev.id, nm, edRoom.value.trim() || 'Nhà', edCat.value, '', edAliases.value.trim()).then(function(r) {
                                    state.mutGen++;
                                    ui.addNotification(null, E('p', [(r && r.message) || 'Đã lưu & đồng bộ!']), (r && r.ok) ? 'info' : 'error');
                                    if (r && r.ok) {
                                        state.editDevId = null;
                                        refreshStatus();
                                    }
                                });
                            }),
                            mkBtn('Hủy', 'font-size: 12px; padding: 6px 10px;', function() {
                                state.mutGen++;
                                state.editDevId = null;
                                renderDeviceCards();
                            })
                        ])
                    ]));
                }
                var isPowerSwitch = (drv === 'tuya_switch' || drv === 'http_relay' || drv === 'tasmota' || drv === 'shelly' || drv === 'wled' || drv === 'yeelight' || drv === 'sonoff_diy');
                if (drv === 'tuya_ir_ac' || dev.type === 'ac') {
                    var st = dev.state || { power: false, temp: 26, mode: 'cool', fan: 'auto', swing: false };
                    var acUnc = !!(st.state_uncertain || dev.state_uncertain);
                    var acPowerTxt = acUnc ? '⚠️ Trạng thái chưa rõ (chưa lưu)' : (st.power ? '🟢 Đang BẬT' : '⚪ Đang TẮT');
                    bodyNodes.push(E('div', { style: 'display: flex; align-items: center; justify-content: space-between; background: #f8fafc; padding: 10px 14px; border-radius: 8px; margin-bottom: 10px;' }, [
                        E('div', {}, [
                            E('div', { style: 'font-size: 26px; font-weight: 850; color: ' + (acUnc ? '#94a3b8' : '#0284c7') + '; line-height: 1.1;' }, [acUnc ? '--°C' : (String(st.temp || 26) + '°C')]),
                            E('div', { style: 'font-size: 11.5px; color: ' + (acUnc ? '#b45309' : '#64748b') + '; margin-top: 2px;' }, [acUnc ? acPowerTxt : (acPowerTxt + ' • ' + String(st.mode || 'cool').toUpperCase() + ' • Gió ' + String(st.fan || 'auto'))])
                        ]),
                        E('div', { style: 'display: flex; gap: 6px;' }, [
                            mkBtn('❄️ Bật', (!acUnc && st.power) ? 'background: #16a34a; color: #fff; border-color: #16a34a;' : '', function() { sendCtrl(dev.id, 'on'); }),
                            mkBtn('🛑 Tắt', (!acUnc && !st.power) ? 'background: #dc2626; color: #fff; border-color: #dc2626;' : '', function() { sendCtrl(dev.id, 'off'); }),
                            mkBtn('➖', 'font-size: 14px;', function() { sendCtrl(dev.id, 'temp_down'); }),
                            mkBtn('➕', 'font-size: 14px;', function() { sendCtrl(dev.id, 'temp_up'); })
                        ])
                    ]));
                    var qt = E('div', { style: 'display: flex; gap: 5px; flex-wrap: wrap; margin-bottom: 8px;' });
                    [24, 25, 26, 27, 28].forEach(function(tp) {
                        var actS = (!acUnc && Number(st.temp) === tp && st.power) ? 'background: #2563eb; color: #fff; border-color: #2563eb;' : '';
                        qt.appendChild(mkBtn(tp + '°C', 'font-size: 11.5px; padding: 4px 9px;' + actS, function() { sendCtrl(dev.id, 'set_temp', String(tp)); }));
                    });
                    bodyNodes.push(qt);

                    var mr = E('div', { style: 'display: flex; gap: 5px; flex-wrap: wrap; margin-bottom: 8px;' });
                    [['cool','❄ Cool'],['dry','💧 Dry'],['fan','🌀 Fan'],['auto','✨ Auto']].forEach(function(pair) {
                        var ms = (!acUnc && st.mode === pair[0]) ? 'background: #0284c7; color: #fff; border-color: #0284c7;' : '';
                        mr.appendChild(mkBtn(pair[1], 'font-size: 11.5px; padding: 4px 8px;' + ms, function() { sendCtrl(dev.id, 'mode', pair[0]); }));
                    });
                    bodyNodes.push(mr);

                    var fr = E('div', { style: 'display: flex; gap: 5px; flex-wrap: wrap;' });
                    [['low','🍃 Nhẹ'],['med','💨 Vừa'],['high','🌪 Mạnh'],['auto','Gió Auto']].forEach(function(pair) {
                        var fs = (!acUnc && st.fan === pair[0]) ? 'background: #0f766e; color: #fff; border-color: #0f766e;' : '';
                        fr.appendChild(mkBtn(pair[1], 'font-size: 11.5px; padding: 4px 8px;' + fs, function() { sendCtrl(dev.id, 'fan', pair[0]); }));
                    });
                    fr.appendChild(mkBtn((!acUnc && st.swing) ? '↕ Đảo: BẬT' : '↕ Đảo gió', (!acUnc && st.swing) ? 'background: #7c3aed; color: #fff; border-color: #7c3aed;' : '', function() { sendCtrl(dev.id, 'swing'); }));
                    fr.appendChild(mkBtn('🔄 Đổi mã', '', function() { sendCtrl(dev.id, 'next_variant'); }));
                    bodyNodes.push(fr);

                } else if (isPowerSwitch) {
                    var swOn = !!(dev.state && dev.state.on);
                    var swUnc = !!(dev.state && dev.state.state_uncertain) || !!dev.state_uncertain;
                    var swTxt = swUnc ? '⚠️ Trạng thái chưa rõ (chưa lưu)' : (swOn ? '🟢 ĐANG BẬT' : '⚪ ĐANG TẮT');
                    var swCol = swUnc ? '#b45309' : (swOn ? '#16a34a' : '#64748b');
                    bodyNodes.push(E('div', { style: 'display: flex; justify-content: space-between; align-items: center; background: #f8fafc; padding: 11px 14px; border-radius: 8px; gap: 8px; flex-wrap: wrap;' }, [
                        E('div', { style: 'font-weight: 800; font-size: 14px; color: ' + swCol + ';' }, [ swTxt ]),
                        E('div', { style: 'display: flex; gap: 6px;' }, [
                            mkBtn('⚡ BẬT', (!swUnc && swOn) ? 'background: #16a34a; color: #fff; border-color: #16a34a;' : '', function() { sendCtrl(dev.id, 'on'); }),
                            mkBtn('🛑 TẮT', (!swUnc && !swOn) ? 'background: #dc2626; color: #fff; border-color: #dc2626;' : '', function() { sendCtrl(dev.id, 'off'); }),
                            mkBtn('🔁 Đảo', '', function() { sendCtrl(dev.id, 'toggle'); })
                        ])
                    ]));
                    var hasBri = Array.isArray(dev.capabilities) && dev.capabilities.indexOf('brightness') !== -1;
                    if (hasBri || drv === 'wled' || drv === 'yeelight') {
                        var curBri = (dev.state && dev.state.brightness) ? Number(dev.state.brightness) : 100;
                        var briUnc = swUnc || !!(dev.state && dev.state.brightness_uncertain);
                        var briTxt = briUnc ? ('⚠️ Độ sáng chưa rõ (lưu cuối: ' + curBri + '%)') : ('🔆 Độ sáng: ' + curBri + '%');
                        var briLbl = E('span', { style: 'font-size: 11.5px; font-weight: 700; color: ' + (briUnc ? '#b45309;' : '#0284c7;') }, [ briTxt ]);
                        var briSlider = E('input', {
                            type: 'range', min: '1', max: '100', value: String(curBri),
                            style: 'flex: 1; min-width: 110px; cursor: pointer;' + (briUnc ? ' opacity: 0.55;' : ''),
                            input: function(ev) { briLbl.textContent = '🔆 Độ sáng: ' + ev.target.value + '%'; },
                            change: function(ev) { sendCtrl(dev.id, 'brightness', String(ev.target.value)); }
                        });
                        bodyNodes.push(E('div', { style: 'display: flex; align-items: center; gap: 8px; margin-top: 8px; background: #f8fafc; padding: 7px 10px; border-radius: 7px;' }, [
                            briLbl, briSlider
                        ]));
                    }

                } else if (drv === 'camera_lan') {
                    var camOn = !(dev.state && dev.state.online === false);
                    bodyNodes.push(E('div', { style: 'display: flex; justify-content: space-between; align-items: center; background: #f8fafc; padding: 10px 12px; border-radius: 8px; gap: 8px; flex-wrap: wrap; margin-bottom: 8px;' }, [
                        E('span', { style: 'font-weight: 800; font-size: 13px; color: ' + (camOn ? '#047857' : '#b91c1c') + ';' }, [ camOn ? '📹 Sẵn sàng trên LAN' : '🔴 Chưa phản hồi' ]),
                        E('div', { style: 'display: flex; gap: 6px; flex-wrap: wrap;' }, [
                            dev.web_url ? mkBtn('🌐 Mở Camera', 'background: #2563eb; color: #fff; border-color: #2563eb; font-size: 12px;', function() {
                                if (dev.web_url_redacted || !/^https?:\/\//i.test(String(dev.web_url || ''))) {
                                    ui.addNotification(null, E('p', ['🔒 URL Camera không hợp lệ hoặc chứa thông tin xác thực đã bị ẩn — vui lòng dùng URL http(s) sạch trước khi mở!']), 'warning');
                                    return;
                                }
                                window.open(dev.web_url, '_blank', 'noopener');
                            }) : E('span', {}),
                            dev.rtsp_url ? mkBtn('📋 Copy RTSP', 'font-size: 12px;', function() {
                                if (dev.rtsp_url_redacted) {
                                    ui.addNotification(null, E('p', ['🔒 URL RTSP có chứa thông tin xác thực đã bị ẩn — vui lòng chỉnh sửa URL sạch (không chứa token/mật khẩu) trước khi sao chép!']), 'warning');
                                    return;
                                }
                                var safeDisp = String(dev.rtsp_url).replace(/^([A-Za-z][A-Za-z0-9+.-]*:\/\/)[^@\/\s]+@/, '$1***@');
                                if (navigator.clipboard && navigator.clipboard.writeText) {
                                    navigator.clipboard.writeText(dev.rtsp_url).then(function() {
                                        ui.addNotification(null, E('p', ['📋 Đã chép link RTSP: ' + safeDisp]), 'info');
                                    }).catch(function(err) {
                                        ui.addNotification(null, E('p', ['❌ Không sao chép được RTSP: ' + err]), 'error');
                                    });
                                } else {
                                    ui.addNotification(null, E('p', ['⚠️ Trình duyệt không hỗ trợ Clipboard API: ' + safeDisp]), 'warning');
                                }
                            }) : E('span', {}),
                            mkBtn('🩺 Ping', 'font-size: 12px;', function() { sendCtrl(dev.id, 'ping'); })
                        ])
                    ]));

                } else if (drv === 'smart_actions') {
                    if (dev.category === 'security') {
                        var secUnc = !!(dev.state && dev.state.state_uncertain) || !!dev.state_uncertain;
                        var am = (dev.state && dev.state.alarm_mode) || 'disarmed';
                        var savedSecLbl = (am === 'sos') ? 'SOS' : (am === 'armed' ? 'Armed' : 'Disarmed');
                        var secBg = secUnc ? '#fffbeb; border-color: #fcd34d;' : ((am === 'sos') ? '#fef2f2; border-color: #fca5a5;' : (am === 'armed' ? '#f0fdf4; border-color: #86efac;' : '#f8fafc; border-color: #cbd5e1;'));
                        var secTxt = secUnc ? ('⚠️ Chưa rõ trạng thái bảo vệ (lưu cuối: ' + savedSecLbl + ')') : ((am === 'sos') ? '🚨 ĐANG BÁO ĐỘNG SOS!' : (am === 'armed' ? '🛡️ ĐANG BẢO VỆ (ARMED)' : '🔓 ĐANG TẮT BẢO VỆ'));
                        var secCol = secUnc ? '#b45309' : ((am === 'sos') ? '#b91c1c' : (am === 'armed' ? '#15803d' : '#475569'));
                        bodyNodes.push(E('div', { style: 'padding: 9px 12px; border-radius: 8px; border: 1.5px solid; background: ' + secBg + ' margin-bottom: 8px; font-weight: 800; font-size: 13px; color: ' + secCol + ';' }, [ secTxt ]));
                    }

                } else if (drv === 'android_tv') {
                    var tvGrid = E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fill, minmax(95px, 1fr)); gap: 6px;' }, [
                        mkBtn('▶ YouTube', 'background: #fef2f2; color: #b91c1c; border-color: #fecaca;', function() { sendCtrl(dev.id, 'cmd', 'mở youtube'); }),
                        mkBtn('📺 DuyTV', 'background: #eff6ff; color: #1d4ed8; border-color: #bfdbfe;', function() { sendCtrl(dev.id, 'cmd', 'mở duytv'); }),
                        mkBtn('🔊 Âm +', '', function() { sendCtrl(dev.id, 'key', '', 'vol_up'); }),
                        mkBtn('🔉 Âm -', '', function() { sendCtrl(dev.id, 'key', '', 'vol_down'); }),
                        mkBtn('🏠 Home', '', function() { sendCtrl(dev.id, 'key', '', 'home'); }),
                        mkBtn('↩ Back', '', function() { sendCtrl(dev.id, 'key', '', 'back'); }),
                        mkBtn('☀ Mở TV', '', function() { sendCtrl(dev.id, 'key', '', 'power'); }),
                        mkBtn('💤 Tắt TV', 'background: #fff1f2; color: #be123c;', function() { sendCtrl(dev.id, 'key', '', 'sleep'); })
                    ]);
                    bodyNodes.push(tvGrid);

                } else {
                    var inLearn = !!state.learnDevices[dev.id];
                    bodyNodes.push(E('div', { style: 'display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px; gap: 6px; flex-wrap: wrap;' }, [
                        mkBtn(inLearn ? '✅ Xong Học Phím' : '📡 Học / Sửa Phím', inLearn ? 'background: #d97706; color: #fff; border-color: #d97706;' : 'background: #fffbeb; color: #b45309; border-color: #fde68a;', function() {
                            state.learnDevices[dev.id] = !inLearn;
                            renderDeviceCards();
                        }),
                        mkBtn('➕ Thêm Nút Mới', 'font-size: 11.5px;', function() {
                            var lbl = prompt('Nhập tên nút mới (VD: Hẹn giờ 2h, Đèn LED):');
                            if (!lbl || !lbl.trim()) return;
                            ui.addNotification(null, E('p', ['📡 Chĩa remote vào S06 Pro bấm nút [' + lbl.trim() + '] trong 12s...']), 'info');
                            callSHLearn(dev.id, '', lbl.trim()).then(function(r) {
                                ui.addNotification(null, E('p', [(r && r.message) || 'Xong!']), r && r.ok ? 'info' : 'error');
                                if (r && r.device) {
                                    for (var i = 0; i < state.devices.length; i++) {
                                        if (state.devices[i].id === dev.id) { state.devices[i] = r.device; break; }
                                    }
                                    renderDeviceCards();
                                }
                            });
                        })
                    ]));
                    if (inLearn) {
                        bodyNodes.push(E('div', { style: 'font-size: 11.5px; color: #b45309; margin-bottom: 6px;' }, '👆 Bấm nút bên dưới rồi chĩa remote thật vào cục S06 Pro bấm 1 lần (12s).'));
                    }
                    var kpad = E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fill, minmax(100px, 1fr)); gap: 6px;' });
                    (Array.isArray(dev.buttons) ? dev.buttons : []).forEach(function(btn) {
                        var hasCode = !!(btn.base64 || btn.proto);
                        var bs = inLearn ? 'background: #fff7ed; color: #c2410c; border-color: #fdba74;' : (hasCode ? 'background: #f8fafc; border-color: #86efac;' : 'background: #f8fafc; color: #94a3b8; border-style: dashed;');
                        var bp = inLearn ? '📡 ' : (btn.base64 ? '✅ ' : (btn.proto ? '⚡ ' : '❔ '));
                        kpad.appendChild(mkBtn(bp + btn.label, 'font-size: 12px; padding: 7px 6px;' + bs, function() {
                                if (inLearn) {
                                    ui.addNotification(null, E('p', ['📡 Chĩa remote vào S06 bấm nút [' + btn.label + '] trong 12s...']), 'info');
                                    state.mutGen++;
                                    var lrnGen = bumpDevGen(dev.id);
                                    callSHLearn(dev.id, btn.id, btn.label).then(function(r) {
                                        if (state.ctrlGenByDev[dev.id] !== lrnGen) return;
                                        state.mutGen++;
                                        ui.addNotification(null, E('p', [(r && r.message) || 'Xong!']), r && r.ok ? 'info' : 'error');
                                        if (r && r.device) {
                                            for (var i = 0; i < state.devices.length; i++) {
                                                if (state.devices[i].id === dev.id) { state.devices[i] = r.device; break; }
                                            }
                                            renderDeviceCards();
                                        }
                                    });
                                } else {
                                    sendCtrl(dev.id, '', '', btn.id);
                                }
                        }));
                    });
                    bodyNodes.push(kpad);
                }

                // Unlimited Actions Grid & Inline Action Adder for all Smart IP Devices
                if (isPowerSwitch || drv === 'camera_lan' || drv === 'smart_actions') {
                    var acts = Array.isArray(dev.actions) ? dev.actions : [];
                    var actDraft = state.editActionDev[dev.id];
                    var actMode = (actDraft && typeof actDraft === 'object') ? actDraft.mode : actDraft;
                    var isAddingAct = (actMode === 'add');
                    var isManageAct = (actMode === 'manage');
                    if (acts.length > 0) {
                        var aGrid = E('div', { style: 'display: flex; gap: 6px; flex-wrap: wrap; margin-top: 8px;' });
                        acts.forEach(function(act) {
                            var aSt = 'font-size: 12px; padding: 5px 10px;';
                            if (act.style === 'success') aSt += 'background: #f0fdf4; color: #15803d; border-color: #86efac;';
                            else if (act.style === 'danger') aSt += 'background: #fef2f2; color: #b91c1c; border-color: #fecaca;';
                            else if (act.style === 'info') aSt += 'background: #eff6ff; color: #1d4ed8; border-color: #bfdbfe;';
                            var btnWrap = E('div', { style: 'display: inline-flex; align-items: center; gap: 2px;' }, [
                                mkBtn((act.icon ? (act.icon + ' ') : '') + act.label, aSt, function() {
                                    if (act.kind === 'open_url') {
                                        if (act.url && !act.url_redacted && !act.requires_edit && /^https?:\/\//i.test(String(act.url))) {
                                            window.open(act.url, '_blank', 'noopener');
                                        } else {
                                            ui.addNotification(null, E('p', ['🔒 URL của nút [' + act.label + '] không hợp lệ hoặc có chứa thông tin xác thực đã bị ẩn — vui lòng dùng URL http(s) sạch!']), 'warning');
                                        }
                                    } else {
                                        sendCtrl(dev.id, 'action', '', act.id);
                                    }
                                }),
                                isManageAct ? mkBtn('✕', 'font-size: 10px; padding: 3px 5px; color: #dc2626; border-color: #fecaca;', function() {
                                    state.mutGen++;
                                    var rmActGen = bumpDevGen(dev.id);
                                    callSHRmAct(dev.id, act.id).then(function(r) {
                                        if (state.ctrlGenByDev[dev.id] !== rmActGen) return;
                                        state.mutGen++;
                                        if (r && r.device) {
                                            for (var i = 0; i < state.devices.length; i++) {
                                                if (state.devices[i].id === dev.id) { state.devices[i] = r.device; break; }
                                            }
                                            renderDeviceCards();
                                        }
                                    });
                                }) : E('span', {})
                            ]);
                            aGrid.appendChild(btnWrap);
                        });
                        bodyNodes.push(aGrid);
                    }
                    bodyNodes.push(E('div', { style: 'display: flex; gap: 6px; margin-top: 8px; flex-wrap: wrap;' }, [
                        mkBtn('➕ Thêm Lệnh', 'font-size: 11px; padding: 3px 8px; background: #eff6ff; color: #1d4ed8; border-color: #bfdbfe;', function() {
                            state.mutGen++;
                            if (isAddingAct) delete state.editActionDev[dev.id];
                            else state.editActionDev[dev.id] = { mode: 'add' };
                            renderDeviceCards();
                        }),
                        acts.length > 0 ? mkBtn(isManageAct ? '✅ Xong' : '⚙️ Xóa bớt nút', 'font-size: 11px; padding: 3px 8px;', function() {
                            state.mutGen++;
                            if (isManageAct) delete state.editActionDev[dev.id];
                            else state.editActionDev[dev.id] = { mode: 'manage' };
                            renderDeviceCards();
                        }) : E('span', {})
                    ]));
                    if (isAddingAct) {
                        if (!state.editActionDev[dev.id] || typeof state.editActionDev[dev.id] !== 'object') {
                            state.editActionDev[dev.id] = { mode: 'add' };
                        }
                        bodyNodes.push(createActionForm(dev.ip || '', function(newAct) {
                            state.mutGen++;
                            var svActGen = bumpDevGen(dev.id);
                            callSHSaveAct(dev.id, newAct.id, newAct.label, newAct.icon, newAct.kind, newAct.url, newAct.body, newAct.ip, newAct.port, newAct.payload, newAct.dp, newAct.dp_val, newAct.style).then(function(r) {
                                if (state.ctrlGenByDev[dev.id] !== svActGen) return;
                                state.mutGen++;
                                ui.addNotification(null, E('p', [(r && r.message) || 'Đã thêm lệnh!']), r && r.ok ? 'info' : 'error');
                                if (r && r.ok && r.device) {
                                    for (var i = 0; i < state.devices.length; i++) {
                                        if (state.devices[i].id === dev.id) { state.devices[i] = r.device; break; }
                                    }
                                    delete state.editActionDev[dev.id];
                                    renderDeviceCards();
                                }
                            });
                        }, function() {
                            state.mutGen++;
                            delete state.editActionDev[dev.id];
                            renderDeviceCards();
                        }, state.editActionDev[dev.id]));
                    }
                }

                devicesGrid.appendChild(E('div', {
                    style: 'background: #ffffff; border: 1.5px solid #e2e8f0; border-radius: 10px; padding: 14px; box-shadow: 0 1px 3px rgba(0,0,0,0.04);'
                }, [cardHeader].concat(bodyNodes)));
            });
        }

        // =========================================================================
        // 3. CONTROLLER & VOICE STATUS CARDS + COLLAPSIBLE CONTROLLER MANAGER
        // =========================================================================
        var ctrlStrip = E('div', { style: 'margin-top: 14px; padding-top: 12px; border-top: 1px solid #e2e8f0;' });
        var ctrlManagerBox = E('div', { style: 'display: none; background: #ffffff; border: 1px solid #cbd5e1; border-radius: 10px; padding: 14px; margin-top: 10px;' });

        function renderControllers() {
            ctrlStrip.innerHTML = '';
            var ctrls = state.controllers || [];
            var activeCnt = 0;
            ctrls.forEach(function(c) { if (c.live_ok || c.online) activeCnt++; });

            var vh = state.voice_hub || {};
            var vhNodes = [];
            if (vh.ok) {
                var vhText = '🎙️ Voice Hub OpenWrt: 🟢 Sẵn sàng';
                if (vh.stt_ok > 0) vhText += ' • ' + vh.stt_ok + ' câu đã nghe';
                if (vh.last_cmd) {
                    var shortCmd = vh.last_cmd.length > 42 ? (vh.last_cmd.slice(0, 42) + '…') : vh.last_cmd;
                    vhText += ' • Lệnh gần nhất: "' + shortCmd + '"';
                }
                vhNodes.push(E('span', {
                    style: 'font-size: 11.5px; font-weight: 650; color: #0f766e; background: #f0fdfa; border: 1px solid #99f6e4; padding: 3px 9px; border-radius: 999px;'
                }, [vhText]));
            }

            ctrlStrip.appendChild(E('div', {
                style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px; margin-bottom: 9px;'
            }, [
                E('div', { style: 'display: flex; align-items: center; gap: 8px; flex-wrap: wrap;' }, [
                    E('span', { style: 'font-size: 13px; font-weight: 800; color: #0f172a;' }, '📡 Trạng Thái Bộ Điều Khiển & Mạch Giọng Nói'),
                    E('span', {
                        style: 'font-size: 11.5px; font-weight: 750; padding: 2px 8px; border-radius: 999px; background: #dcfce7; color: #15803d;'
                    }, [ activeCnt + '/' + ctrls.length + ' đang hoạt động' ])
                ]),
                E('div', { style: 'display: flex; gap: 6px; flex-wrap: wrap; align-items: center;' }, vhNodes)
            ]));

            var cardsGrid = E('div', {
                style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(265px, 1fr)); gap: 10px;'
            });

            ctrls.forEach(function(c) {
                var isVoice = (c.kind === 'esp32_voice');
                var icon = isVoice ? '🎙️' : '📡';
                var ok = !!(c.live_ok || c.online);
                var badgeBg = ok ? '#16a34a' : '#dc2626';
                var badgeTxt = ok ? (c.voice_active ? '🟢 Đang hoạt động • Đang nghe' : '🟢 Đang hoạt động') : '🔴 Ngắt kết nối';
                var cardBg = ok ? '#f0fdf4' : '#fef2f2';
                var cardBorder = ok ? '#86efac' : '#fecaca';

                var metaLine = '📍 ' + (c.room || 'Nhà') + ' • IP: ' + (c.ip || '--') + (c.via_node ? (' • 📡 ' + c.via_node) : '');
                var detailLine = '';
                if (isVoice) {
                    if (c.voice_active) {
                        var agoTxt = fmtAgo(c.last_seen_ago_s);
                        detailLine = '🎤 Thu âm trực tuyến (UDP 8995)' + (agoTxt ? (' • Tín hiệu ' + agoTxt) : '');
                        if (c.packets > 0) detailLine += ' • ' + c.packets + ' lượt nói';
                    } else if (ok) {
                        detailLine = '📶 Đã kết nối Wi-Fi LAN • Sẵn sàng nghe lệnh giọng nói';
                    } else {
                        detailLine = '⚠️ Chưa cấp nguồn hoặc mất kết nối Wi-Fi';
                    }
                } else {
                    var env = (c.temp_c !== undefined && c.temp_c !== null) ? ('🌡 ' + c.temp_c + '°C / ' + (c.humidity || '--') + '% • ') : '';
                    detailLine = ok ? (env + 'Kết nối Tuya Local v3.5 ổn định') : '⚠️ Mất kết nối tới cục hồng ngoại S06';
                }

                var subChildren = [
                    E('div', { style: 'font-size: 11.5px; color: #334155; font-weight: 600; margin-top: 5px;' }, [metaLine]),
                    E('div', { style: 'font-size: 11.5px; color: ' + (ok ? '#15803d' : '#b91c1c') + '; font-weight: 700; margin-top: 3px;' }, [detailLine])
                ];
                if (isVoice && c.last_text) {
                    var lt = c.last_text.length > 38 ? (c.last_text.slice(0, 38) + '…') : c.last_text;
                    subChildren.push(E('div', { style: 'font-size: 11px; color: #475569; margin-top: 3px;' }, ['💬 Vừa nói: "' + lt + '"']));
                }

                cardsGrid.appendChild(E('div', {
                    style: 'padding: 10px 12px; border-radius: 9px; border: 1.5px solid ' + cardBorder + '; background: ' + cardBg + ';'
                }, [
                    E('div', { style: 'display: flex; justify-content: space-between; align-items: center; gap: 6px; flex-wrap: wrap;' }, [
                        E('span', { style: 'font-size: 13px; font-weight: 800; color: #0f172a;' }, [icon + ' ' + c.name]),
                        E('span', {
                            style: 'font-size: 11px; font-weight: 800; padding: 2px 8px; border-radius: 999px; background: ' + badgeBg + '; color: #ffffff; white-space: nowrap;'
                        }, [badgeTxt])
                    ])
                ].concat(subChildren)));
            });
            ctrlStrip.appendChild(cardsGrid);

            ctrlManagerBox.innerHTML = '';
            ctrlManagerBox.appendChild(E('div', { style: 'display: flex; justify-content: space-between; align-items: center; margin-bottom: 10px; flex-wrap: wrap; gap: 8px;' }, [
                E('b', { style: 'font-size: 14px; color: #0f172a;' }, '📡 Danh Sách Cục S06 Pro & Mạch Giọng Nói ESP32-C3'),
                mkBtn('➕ Thêm S06 / Mạch ESP32 Mới', 'background: #2563eb; color: #fff; border-color: #2563eb; font-size: 12px;', function() { openAddModal('ctrl'); })
            ]));
            ctrls.forEach(function(c) {
                var ok = !!(c.live_ok || c.online);
                var keyIn = E('input', { type: 'password', class: 'cbi-input-text', placeholder: c.has_key ? 'Đã lưu Key 16 ký tự (nhập mới nếu muốn đổi)' : 'Nhập Local Key 16 ký tự', style: 'width: 220px; font-size: 12px;' });
                var ipIn = E('input', { type: 'text', class: 'cbi-input-text', value: c.ip || '', style: 'width: 120px; font-size: 12px;' });
                var roomIn = E('input', { type: 'text', class: 'cbi-input-text', value: c.room || '', style: 'width: 110px; font-size: 12px;' });
                ctrlManagerBox.appendChild(E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap; align-items: center; padding: 8px; border: 1px solid #e2e8f0; border-radius: 8px; margin-bottom: 6px; background: #f8fafc;' }, [
                    E('span', { style: 'font-weight: 750; font-size: 12.5px; min-width: 205px;' }, [(ok ? '🟢 ' : '🔴 ') + ((c.kind === 'esp32_voice') ? '🎙️ ' : '📡 ') + c.name]),
                    ipIn,
                    roomIn,
                    (c.kind === 'tuya_ir') ? keyIn : E('span', { style: 'font-size: 11.5px; color: #64748b;' }, [c.status_label || 'UDP Voice Port 8995']),
                    mkBtn('💾 Lưu', 'font-size: 11.5px; padding: 4px 10px;', function() {
                        callSHSaveCtrl(c.id, c.kind, c.name, roomIn.value.trim(), ipIn.value.trim(), c.mac || '', c.device_id || '', keyIn.value.trim(), c.control_type || 1).then(function(r) {
                            keyIn.value = '';
                            ui.addNotification(null, E('p', [(r && r.message) || 'Đã lưu!']), r && r.ok ? 'info' : 'error');
                            refreshStatus();
                        });
                    }),
                    (!c.is_default) ? mkBtn('🗑️', 'font-size: 11px; padding: 4px 8px; color: #dc2626;', function() {
                        if (!confirm('Xóa bộ điều khiển "' + c.name + '"?')) return;
                        callSHRmCtrl(c.id).then(function() { refreshStatus(); });
                    }) : E('span', {})
                ]));
            });
        }


        var autoDiscBox = E('div', { style: 'margin-top: 12px; display: none; padding: 11px 13px; background: #ecfdf5; border: 1.5px solid #86efac; border-radius: 10px;' });
        var autoDiscInFlight = false;
        var autoDiscLastTs = 0;

        function renderAutoDiscoveryBox(items, scanning) {
            autoDiscBox.innerHTML = '';
            if (scanning) {
                autoDiscBox.style.display = 'block';
                autoDiscBox.appendChild(E('div', { style: 'font-size: 12.5px; font-weight: 700; color: #047857;' }, '🔍 Đang tự quét thiết bị thông minh mới (Ổ cắm, Loa, Đèn, TV, Camera) trên Router Chính & Router Phụ...'));
                return;
            }
            var pending = (items || []).filter(function(d) { return d && !d.already_added && d.confidence !== 'generic'; });
            var prio = { tuya_switch: 5, esp32_voice: 5, tasmota: 4, shelly: 4, wled: 4, yeelight: 4, sonoff_diy: 4, http_relay: 4, smart_actions: 3, android_tv: 2, camera_lan: 1 };
            pending.sort(function(a, b) {
                return (prio[b.suggested_driver] || 0) - (prio[a.suggested_driver] || 0);
            });
            if (pending.length === 0) {
                autoDiscBox.style.display = 'none';
                return;
            }
            autoDiscBox.style.display = 'block';
            autoDiscBox.appendChild(E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 6px; margin-bottom: 8px;' }, [
                E('span', { style: 'font-size: 13px; font-weight: 800; color: #065f46;' }, [ '📡 Tự Quét Phát Hiện ' + pending.length + ' Thiết Bị Mới Chưa Thêm (Router Chính & Router Phụ)' ]),
                mkBtn('🔄 Tự quét lại', 'font-size: 11.5px; padding: 4px 10px; background: #ffffff; color: #047857; border-color: #6ee7b7;', function() { runDashboardAutoScan(true); })
            ]));
            var listWrap = E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(265px, 1fr)); gap: 8px;' });
            pending.forEach(function(it) {
                listWrap.appendChild(E('div', { style: 'display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 8px 10px; background: #ffffff; border: 1px solid #a7f3d0; border-radius: 8px; flex-wrap: wrap;' }, [
                    E('div', { style: 'flex: 1; min-width: 170px;' }, [
                        E('div', { style: 'font-size: 12.5px; font-weight: 800; color: #0f172a;' }, [catIcon(it.suggested_category) + ' ' + (it.suggested_name || it.ip)]),
                        E('div', { style: 'font-size: 11px; color: #475569; margin-top: 2px;' }, [(it.detected_kind || '') + ' • ' + it.ip + (it.via_node ? (' • 📡 ' + it.via_node) : '')])
                    ]),
                    mkBtn('➕ Thêm Ngay', 'background: #059669; color: #ffffff; border-color: #059669; font-size: 11.5px; padding: 5px 10px;', function() {
                        openAddModal('auto', false, it);
                    })
                ]));
            });
            autoDiscBox.appendChild(listWrap);
        }

        function runDashboardAutoScan(force) {
            var nowMs = Date.now();
            if (autoDiscInFlight) return;
            if (!force && autoDiscLastTs > 0 && (nowMs - autoDiscLastTs) < 45000) return;
            autoDiscInFlight = true;
            var myScanGen = ++state.scanGen;
            if (state.autoScanItems.length === 0 || force) renderAutoDiscoveryBox([], true);
            callSHScanLan().then(function(r) {
                if (myScanGen !== state.scanGen) return;
                autoDiscLastTs = Date.now();
                var devs = (r && Array.isArray(r.devices)) ? r.devices : [];
                state.autoScanItems = devs;
                renderAutoDiscoveryBox(devs, false);
            }).catch(function() {
                if (myScanGen !== state.scanGen) return;
                if (state.autoScanItems.length === 0) autoDiscBox.style.display = 'none';
            }).then(function() {
                autoDiscInFlight = false;
            });
        }

        var statusErrBanner = E('div', {
            style: 'display: none; background: #fef2f2; color: #991b1b; border: 1.5px solid #fca5a5; border-radius: 8px; padding: 10px 14px; margin-bottom: 12px; font-size: 13px; font-weight: 700;'
        });

        function pruneStaleDrafts() {
            var liveIds = {};
            (state.devices || []).forEach(function(d) { if (d && d.id) liveIds[d.id] = true; });
            if (state.editDevId && !liveIds[state.editDevId]) state.editDevId = null;
            var map = state.editActionDev || {};
            Object.keys(map).forEach(function(k) {
                if (!map[k] || !liveIds[k]) delete map[k];
            });
        }

        function hasOpenActionDraft() {
            pruneStaleDrafts();
            var map = state.editActionDev || {};
            return Object.keys(map).some(function(k) { return !!map[k]; });
        }

        function refreshStatus() {
            var reqSeq = ++state.pollSeq;
            var reqMutGen = state.mutGen;
            callSHStatus().then(function(res) {
                if (reqSeq < state.pollSeq || reqMutGen !== state.mutGen) {
                    return;
                }
                if (!res || !res.ok) {
                    statusErrBanner.textContent = '❌ ' + ((res && res.message) || 'Không thể tải cấu hình Smart Home (tệp cấu hình có thể bị lỗi hoặc hệ thống đang bận)!');
                    statusErrBanner.style.display = 'block';
                    return;
                }
                statusErrBanner.style.display = 'none';
                state.controllers = Array.isArray(res.controllers) ? res.controllers : [];
                state.devices = Array.isArray(res.devices) ? res.devices : [];
                pruneStaleDrafts();
                state.lan_tvs = Array.isArray(res.lan_tvs) ? res.lan_tvs : [];
                state.rooms = Array.isArray(res.rooms) ? res.rooms : [];
                state.voice_hub = res.voice_hub || null;

                if (modalMgr) modalMgr.syncControllers(state.controllers);
                renderRoomPills();
                if (!state.editDevId && !hasOpenActionDraft()) {
                    renderDeviceCards();
                }
                renderControllers();
                if (state.autoScanItems.length > 0 && !autoDiscInFlight) renderAutoDiscoveryBox(state.autoScanItems, false);
            }).catch(function(err) {
                if (reqSeq < state.pollSeq || reqMutGen !== state.mutGen) return;
                statusErrBanner.textContent = '⚠️ Lỗi kết nối RPCD Smart Home: ' + err;
                statusErrBanner.style.display = 'block';
                ctrlStrip.innerHTML = '<span style="color:#b91c1c;font-weight:700;">⚠️ Lỗi kết nối RPCD Smart Home</span>';
            });
        }

        modalMgr = shModal.createAddModal(state, refreshStatus);

        var pane = E('div', {
            class: 'cbi-section',
            style: 'display: none; padding: 16px; background: #f8fafc; border-radius: 10px; border: 1px solid #e2e8f0;'
        }, [
            headerBar,
            statusErrBanner,
            roomBar,
            devicesGrid,
            autoDiscBox,
            ctrlStrip,
            ctrlManagerBox,
            modalMgr.overlay
        ]);

        var hasLoadedOnce = false;
        var pollTimer = null;
        function startPollTimer() {
            if (pollTimer !== null) return;
            pollTimer = setInterval(function() {
                if (!pane.isConnected) {
                    clearInterval(pollTimer);
                    pollTimer = null;
                    return;
                }
                if (pane.style.display !== 'none' && !document.hidden && !modalMgr.isOpen() && !state.showCtrlsPanel && !state.editDevId && !hasOpenActionDraft()) {
                    refreshStatus();
                }
            }, 15000);
        }
        pane._onShow = function() {
            startPollTimer();
            if (!hasLoadedOnce) {
                hasLoadedOnce = true;
                refreshStatus();
            }
            runDashboardAutoScan(false);
        };
        startPollTimer();
        return pane;
    }
});
// [/VERIFIED-GOLDEN]
