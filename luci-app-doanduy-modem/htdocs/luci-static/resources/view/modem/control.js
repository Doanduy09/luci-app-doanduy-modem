// [VERIFIED-GOLDEN: part4-luci-view-modem-control-shell-v300 | 2027-01-01 | DO NOT MODIFY UNLESS TARGETED]
// Capability-Driven Mesh-First Master Shell for DOANDUY Modular Suite (v3.0.0)
// Core (always present): Auto-Mesh Đa Chip + OTA + NSS/HNAT/WED Optimizer
// Click-to-add modules loaded dynamically ONLY when installed (never 404s, never hides broken installed tabs!)
'use strict';
'require view';
'require rpc';

var callCapabilities      = rpc.declare({ object: 'doanduy.ota', method: 'capabilities', expect: { } });
var callSMSInfo           = rpc.declare({ object: 'luci.sms-status', method: 'getSMSInfo', expect: { } });
var callGetPorts          = rpc.declare({ object: 'luci.sms-status', method: 'getAvailablePorts', expect: { } });
var callSimGetState       = rpc.declare({ object: 'doanduy.sim', method: 'getState', expect: { } });
var callGetSentinelConfig = rpc.declare({ object: 'doanduy.vault', method: 'get', expect: { } });
var callRemoteStatus      = rpc.declare({ object: 'doanduy.remote', method: 'status', expect: { } });
var callRfStatus          = rpc.declare({ object: 'doanduy.rf', method: 'getStatus', expect: { } });
var callOtaStatus         = rpc.declare({ object: 'doanduy.ota', method: 'status', expect: { } });

function withTimeout(promise, ms, fallback) {
    return new Promise(function(resolve) {
        var done = false;
        var timer = setTimeout(function() {
            if (!done) {
                done = true;
                var fb = (fallback && typeof fallback === 'object') ? Object.assign({ _timed_out: true }, fallback) : fallback;
                resolve(fb);
            }
        }, ms);
        Promise.resolve(promise).then(function(val) {
            if (!done) { done = true; clearTimeout(timer); resolve(val || fallback); }
        }).catch(function() {
            if (!done) {
                done = true;
                clearTimeout(timer);
                var fb = (fallback && typeof fallback === 'object') ? Object.assign({ _load_error: true }, fallback) : fallback;
                resolve(fb);
            }
        });
    });
}

function loadCapModule(modName, exportName) {
    var reqFn = exportName || 'renderPane';
    return Promise.resolve().then(function() {
        return L.require(modName);
    }).then(function(mod) {
        if (!mod || typeof mod[reqFn] !== 'function') {
            return { _mod_error: 'Invalid module export: ' + modName };
        }
        return mod;
    }).catch(function(err) {
        return { _mod_error: String((err && err.message) || err || ('Failed to load ' + modName)), _mod_name: modName };
    });
}

function renderModuleErrorPane(title, errObj) {
    return E('div', {
        class: 'cbi-section',
        style: 'padding: 18px 20px; background: #fef2f2; border: 1px solid #fecaca; border-radius: 10px; color: #991b1b;'
    }, [
        E('h3', { style: 'margin: 0 0 8px; font-size: 16px;' }, [ '⚠️ Không tải được mô-đun đã cài: ' + title ]),
        E('p', { style: 'margin: 0 0 12px; font-size: 13px;' }, [
            String((errObj && errObj._mod_error) || 'Lỗi JS/cache LuCI')
        ]),
        E('button', {
            type: 'button',
            class: 'btn',
            click: function() { window.location.reload(); }
        }, [ '🔄 Tải lại trang' ])
    ]);
}

return view.extend({
    title: _('Auto-Mesh & Tiện Ích DoanDuy'),

    load: function() {
        return withTimeout(callCapabilities(), 3500, null).then(function(caps) {
            // Backward compatibility: if old rpcd backend lacks capabilities(), probe all full-suite tabs.
            var hasCaps = !!(caps && caps.modules && typeof caps.modules === 'object');
            var mods = hasCaps ? caps.modules : {
                mesh: true, ota: true, mwan: true, dialer: true, sms: true, rf: true,
                adshield: true, smarthome: true, sentinel: true
            };
            var simOk = hasCaps ? (mods.sms === true && caps.sim_rpc !== false) : true;
            var hasSms = mods.sms === true;
            var hasRf = mods.rf === true;

            return Promise.all([
                Promise.resolve(mods),
                hasSms ? withTimeout(callSMSInfo(), 8500, {}) : Promise.resolve({}),
                (hasSms || hasRf) ? withTimeout(callGetPorts(), 8500, {}) : Promise.resolve({}),
                simOk  ? withTimeout(callSimGetState(), 6500, {}) : Promise.resolve({}),
                loadCapModule('doanduy.tab_mesh'),
                loadCapModule('doanduy.tab_ota'),
                mods.mwan      ? loadCapModule('doanduy.tab_mwan')      : Promise.resolve(null),
                hasSms         ? loadCapModule('doanduy.tab_sms')       : Promise.resolve(null),
                hasRf          ? loadCapModule('doanduy.tab_modem')     : Promise.resolve(null),
                mods.sentinel  ? loadCapModule('doanduy.tab_sentinel')  : Promise.resolve(null),
                mods.smarthome ? loadCapModule('doanduy.smarthome')     : Promise.resolve(null),
                Promise.resolve(hasCaps ? String(caps.wwan_manager || 'none') : 'duydoan5g'),
                loadCapModule('doanduy.card_shield_opt', 'renderCard')
            ]);
        });
    },

    render: function(data) {
        var isLegacyData = !Array.isArray(data) || data.length < 12;
        var mods           = isLegacyData ? { mesh: true, ota: true, mwan: true, dialer: true, sms: true, rf: true, adshield: true, smarthome: true, sentinel: true } : (data[0] || { mesh: true, ota: true });
        var smsRes         = (isLegacyData ? data[0] : data[1]) || {};
        var portsData      = (isLegacyData ? data[1] : data[2]) || {};
        var cellRes        = {};
        var simMgrData     = (isLegacyData ? data[2] : data[3]) || {};
        var _tabMesh       = isLegacyData ? (typeof tabMesh !== 'undefined' ? tabMesh : null) : data[4];
        var _tabOta        = isLegacyData ? (typeof tabOta !== 'undefined' ? tabOta : null) : data[5];
        var _tabMwan       = isLegacyData ? (typeof tabMwan !== 'undefined' ? tabMwan : null) : data[6];
        var _tabSms        = isLegacyData ? (typeof tabSms !== 'undefined' ? tabSms : null) : data[7];
        var _tabModem      = isLegacyData ? (typeof tabModem !== 'undefined' ? tabModem : null) : data[8];
        var _tabSentinel   = isLegacyData ? (typeof tabSentinel !== 'undefined' ? tabSentinel : null) : data[9];
        var _smarthome     = isLegacyData ? (typeof smarthome !== 'undefined' ? smarthome : null) : data[10];
        var wwanManager    = isLegacyData ? 'duydoan5g' : (data[11] || 'none');
        var _cardShieldOpt = (isLegacyData || data.length < 13) ? (typeof cardShieldOpt !== 'undefined' ? cardShieldOpt : null) : data[12];
        var hasSms         = !!mods.sms;
        var hasRf          = !!mods.rf;
        var hasModemTab    = hasSms || hasRf;
        var missingPort    = 'Chưa tìm thấy cổng AT';
        var activePort = [portsData.current_port, smsRes.port].find(function(port) {
            return typeof port === 'string' && port.indexOf('/dev/') === 0;
        }) || missingPort;
        var portListeners = [];

        if (typeof document !== 'undefined' && document.head && !document.getElementById('dd-luci-compact-css')) {
            var st = document.createElement('style');
            st.id = 'dd-luci-compact-css';
            st.textContent = [
                '.main-left .sidenav-header .brand, .main-left .nav li a[href*="admin/modem"] { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; word-break: keep-all; }',
                '.main-left .sidenav-header .brand { font-size: 16px !important; letter-spacing: 0.4px !important; padding-left: 10px !important; padding-right: 10px !important; }',
                '.dd-sms-row:hover { border-color: #93c5fd !important; background: #f8fafc !important; }',
                '@media (max-width: 640px) { .dd-sms-line { flex-wrap: wrap !important; gap: 6px !important; } .dd-sms-preview-wrap { flex-basis: 100% !important; order: 10 !important; } }'
            ].join('\n');
            document.head.appendChild(st);
        }

        function hasValidIccidVal(v) {
            return typeof v === 'string' && (/[0-9]{6}/.test(v) || /\*{3}/.test(v));
        }
        var hasLocalModem = hasModemTab && !!(
            smsRes._timed_out || smsRes._load_error ||
            portsData._timed_out || portsData._load_error ||
            simMgrData._timed_out || simMgrData._load_error ||
            activePort !== missingPort ||
            smsRes.sim_detected === true ||
            Number(smsRes.sim_detected) === 1 ||
            hasValidIccidVal(smsRes.iccid) ||
            hasValidIccidVal(smsRes.inbox_data && smsRes.inbox_data.iccid) ||
            hasValidIccidVal(simMgrData.active_iccid) ||
            hasValidIccidVal(simMgrData.masked_iccid) ||
            (Array.isArray(portsData.ports) && portsData.ports.length > 0) ||
            (Array.isArray(portsData.available_ports) && portsData.available_ports.length > 0) ||
            (Array.isArray(portsData.ports_meta) && portsData.ports_meta.length > 0) ||
            (Array.isArray(portsData.modems) && portsData.modems.length > 0) ||
            (portsData.lsusb_wwan && portsData.lsusb_wwan.detected === true)
        );
        var initialTab = (hasModemTab && hasLocalModem) ? 'modem_sim' : 'mesh';
        var currentMainTab = initialTab;
        var currentSubTab = hasSms ? 'sms' : 'rf';
        var subBtnSms = null;
        var subBtnRf = null;
        var smsPaneNode = null;
        var modemPaneNode = null;

        function switchModemSubTab(subKey) {
            if (subKey === 'sms' && !hasSms) subKey = 'rf';
            if (subKey === 'rf' && !hasRf) subKey = 'sms';
            currentSubTab = (subKey === 'rf') ? 'rf' : 'sms';
            if (currentMainTab !== 'modem_sim') switchSubTab('modem_sim');
            var isSms = (currentSubTab === 'sms');
            if (smsPaneNode) smsPaneNode.style.display = isSms ? 'block' : 'none';
            if (modemPaneNode) modemPaneNode.style.display = isSms ? 'none' : 'block';
            if (subBtnSms) {
                subBtnSms.style.background = isSms ? '#2563eb' : 'transparent';
                subBtnSms.style.color = isSms ? '#ffffff' : '#475569';
            }
            if (subBtnRf) {
                subBtnRf.style.background = !isSms ? '#2563eb' : 'transparent';
                subBtnRf.style.color = !isSms ? '#ffffff' : '#475569';
            }
            if (!isSms && modemPaneNode && typeof modemPaneNode._onShow === 'function') {
                try { modemPaneNode._onShow(); } catch (e) {}
            }
        }

        var sharedCtx = {
            capabilities: mods,
            cardShieldOpt: (_cardShieldOpt && !_cardShieldOpt._mod_error) ? _cardShieldOpt : null,
            wwanManager: wwanManager,
            smsRes: smsRes,
            portsData: portsData,
            cellRes: cellRes,
            simMgrData: simMgrData,
            rfStatus: {},
            embeddedInMergedTab: true,
            getActivePort: function() { return activePort; },
            setActivePort: function(newP) {
                activePort = newP;
                portListeners.forEach(function(fn) { try { fn(newP); } catch (e) {} });
            },
            onPortChange: function(fn) {
                if (typeof fn === 'function') portListeners.push(fn);
            },
            switchTab: function(k) { switchSubTab(k); },
            switchModemSubTab: switchModemSubTab
        };

        function safeRenderPane(label, mod, passCtx) {
            if (!mod) return null;
            if (mod._mod_error) return renderModuleErrorPane(label, mod);
            try {
                return passCtx ? mod.renderPane(sharedCtx) : mod.renderPane();
            } catch (e) {
                return renderModuleErrorPane(label, { _mod_error: String((e && e.message) || e || 'renderPane failed') });
            }
        }

        function deferredPane(module, loadData, visible, label) {
            if (!module) return null;
            if (module._mod_error) return renderModuleErrorPane(label || 'Module', module);
            var host = E('div', { style: 'display: none;' }, [_('Loading…')]);
            var pane, pending;
            host._onShow = function() {
                if (pane) {
                    if (pane._onShow) pane._onShow();
                    return;
                }
                if (pending) return;
                pending = true;
                Promise.resolve().then(loadData).then(function() {
                    if (!root.isConnected) return;
                    try {
                        pane = module.renderPane(sharedCtx);
                    } catch (e) {
                        pane = renderModuleErrorPane(label || 'Module', { _mod_error: String((e && e.message) || e || 'renderPane failed') });
                    }
                    pane.style.display = 'block';
                    host.replaceChildren(pane);
                    if (visible() && pane._onShow) pane._onShow();
                }).catch(function() {
                    pending = false;
                    if (!pane && root.isConnected)
                        host.replaceChildren(E('button', { type: 'button', class: 'btn', click: host._onShow }, [_('Retry')]));
                });
            };
            return host;
        }

        var rfReady;
        function loadRf() {
            if (!hasRf) return Promise.resolve();
            if (!rfReady) {
                rfReady = withTimeout(Promise.resolve().then(callRfStatus), 8500, {}).then(function(status) {
                    if (!root.isConnected) return;
                    sharedCtx.rfStatus = status;
                    if (activePort === missingPort && status.at_probe_ok === true &&
                        typeof status.at_port === 'string' && status.at_port.indexOf('/dev/') === 0)
                        sharedCtx.setActivePort(status.at_port);
                    if (status.imei && smsPaneNode && smsPaneNode.querySelectorAll)
                        smsPaneNode.querySelectorAll('span').forEach(function(el) {
                            if (el.textContent === 'IMEI: Chưa đọc IMEI')
                                el.textContent = 'IMEI: ' + status.imei;
                        });
                });
            }
            return rfReady;
        }

        var mergedModemSimPane = null;
        if (hasModemTab) {
            if (hasSms) {
                smsPaneNode = safeRenderPane('SIM & SMS', _tabSms, true);
                if (smsPaneNode) smsPaneNode.style.display = (currentSubTab === 'sms') ? 'block' : 'none';
            }
            if (hasRf) {
                modemPaneNode = deferredPane(_tabModem, loadRf, function() {
                    return currentMainTab === 'modem_sim' && currentSubTab === 'rf';
                }, 'Modem 5G, Băng Tần & Lệnh AT');
            }
            var subBtns = [];
            if (hasSms) {
                subBtnSms = E('button', {
                    type: 'button',
                    class: 'btn',
                    style: 'padding: 7px 14px; font-weight: 750; font-size: 13px; border-radius: 7px; border: none; cursor: pointer; background: ' + (currentSubTab === 'sms' ? '#2563eb' : 'transparent') + '; color: ' + (currentSubTab === 'sms' ? '#ffffff' : '#475569') + ';',
                    click: function() { switchModemSubTab('sms'); }
                }, '📬 SIM & Tin Nhắn SMS');
                subBtns.push(subBtnSms);
            }
            if (hasRf) {
                subBtnRf = E('button', {
                    type: 'button',
                    class: 'btn',
                    style: 'padding: 7px 14px; font-weight: 750; font-size: 13px; border-radius: 7px; border: none; cursor: pointer; background: ' + (currentSubTab === 'rf' ? '#2563eb' : 'transparent') + '; color: ' + (currentSubTab === 'rf' ? '#ffffff' : '#475569') + ';',
                    click: function() { switchModemSubTab('rf'); }
                }, '📶 Modem 5G, Băng Tần & Lệnh AT');
                subBtns.push(subBtnRf);
            }
            mergedModemSimPane = E('div', {
                class: 'cbi-section',
                style: 'display: ' + (initialTab === 'modem_sim' ? 'block' : 'none') + '; padding: 18px 20px; background: #ffffff; border-radius: 10px; border: 1px solid #e2e8f0;'
            }, [
                E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 10px; border-bottom: 1px solid #f1f5f9; padding-bottom: 12px; margin-bottom: 14px;' }, [
                    E('h3', { style: 'margin: 0; font-size: 17.5px; font-weight: 800; color: #1e293b;' }, '📶 Quản Lý SIM, SMS & Modem 5G'),
                    subBtns.length > 1 ? E('div', { style: 'display: inline-flex; gap: 4px; padding: 3px; background: #f1f5f9; border-radius: 9px; border: 1px solid #e2e8f0; flex-wrap: wrap;' }, subBtns) : ''
                ]),
                smsPaneNode || '',
                modemPaneNode || ''
            ]);
            mergedModemSimPane._onShow = function() {
                if (currentSubTab === 'rf' && modemPaneNode && typeof modemPaneNode._onShow === 'function') {
                    try { modemPaneNode._onShow(); } catch (e) {}
                }
            };
        }

        function loadSentinel() {
            return Promise.all([
                withTimeout(Promise.resolve().then(callGetSentinelConfig), 4500, null),
                withTimeout(Promise.resolve().then(callRemoteStatus), 4000, { _load_incomplete: true })
            ]).then(function(values) {
                if (!values[0]) throw new Error('Sentinel unavailable');
                sharedCtx.sentinelConfig = values[0];
                sharedCtx.remoteState = values[1];
            });
        }

        var tabButtons = [];
        var tabPanes = {};

        if (hasModemTab && mergedModemSimPane) {
            tabButtons.push({ id: 'tab-btn-modem-sim', key: 'modem_sim', icon: '📶', title: 'SIM, SMS & Modem 5G' });
            tabPanes.modem_sim = mergedModemSimPane;
        }
        if (mods.mwan && _tabMwan) {
            tabButtons.push({ id: 'tab-btn-mwan', key: 'mwan', icon: '🚀', title: 'Gộp Băng Thông' });
            tabPanes.mwan = safeRenderPane('Gộp Băng Thông', _tabMwan, true);
        }
        tabButtons.push({ id: 'tab-btn-mesh', key: 'mesh', icon: '🌐', title: 'Auto-Mesh Đa Chip' });
        tabPanes.mesh = _tabMesh
            ? safeRenderPane('Auto-Mesh Đa Chip', _tabMesh, true)
            : renderModuleErrorPane('Auto-Mesh Đa Chip', { _mod_error: 'Missing tabMesh' });
        if (!mods.mwan && _cardShieldOpt && !_cardShieldOpt._mod_error && tabPanes.mesh && typeof tabPanes.mesh.appendChild === 'function') {
            var shieldOptCard = _cardShieldOpt.renderCard({
                hasAdshield: !!mods.adshield,
                hasMwan: false
            });
            if (shieldOptCard) tabPanes.mesh.appendChild(shieldOptCard);
        }

        if (mods.sentinel && _tabSentinel) {
            tabButtons.push({ id: 'tab-btn-sentinel', key: 'sentinel', icon: '🤖', title: 'Telegram, AI & Từ Xa' });
            tabPanes.sentinel = deferredPane(_tabSentinel, loadSentinel, function() { return currentMainTab === 'sentinel'; }, 'Telegram, AI & Từ Xa');
        }
        if (mods.smarthome && _smarthome) {
            tabButtons.push({ id: 'tab-btn-smarthome', key: 'smarthome', icon: '🏠', title: 'Thiết Bị Điều Khiển Nhà' });
            tabPanes.smarthome = safeRenderPane('Thiết Bị Điều Khiển Nhà', _smarthome, false);
        }
        tabButtons.push({ id: 'tab-btn-ota', key: 'ota', icon: '🔄', title: 'Cập Nhật OTA' });
        tabPanes.ota = _tabOta
            ? safeRenderPane('Cập Nhật OTA', _tabOta, true)
            : renderModuleErrorPane('Cập Nhật OTA', { _mod_error: 'Missing tabOta' });

        var tabBtnEls = {};
        var otaBadgeDot = E('span', {
            style: 'width: 6px; height: 6px; border-radius: 50%; background: #ffffff; display: inline-block;'
        });
        var otaBadgeTxt = E('span', {}, ['1 mới']);
        var otaBadgeEl = E('span', {
            id: 'dd-ota-tab-badge',
            style: 'display: none; align-items: center; gap: 4px; margin-left: 3px; padding: 1.5px 7px; border-radius: 999px; background: #f59e0b; color: #ffffff; font-size: 10.5px; font-weight: 800; line-height: 1.3; box-shadow: 0 1px 3px rgba(245,158,11,0.45);'
        }, [otaBadgeDot, otaBadgeTxt]);

        function switchSubTab(targetKey, opts) {
            if (targetKey === 'sms') { if (hasSms) switchModemSubTab('sms'); return; }
            if (targetKey === 'modem') { if (hasRf) switchModemSubTab('rf'); return; }
            if (!tabPanes[targetKey]) targetKey = 'mesh';
            currentMainTab = targetKey;
            tabButtons.forEach(function(b) {
                var btnEl = tabBtnEls[b.key] || (typeof document !== 'undefined' && document.getElementById ? document.getElementById(b.id) : null);
                var paneEl = tabPanes[b.key];
                if (btnEl && paneEl) {
                    var act = (b.key === targetKey);
                    btnEl.style.background  = act ? '#2563eb' : '#ffffff';
                    btnEl.style.color       = act ? '#ffffff' : '#334155';
                    btnEl.style.borderColor = act ? '#2563eb' : '#cbd5e1';
                    paneEl.style.display    = act ? 'block' : 'none';
                    if (act && typeof paneEl._onShow === 'function') {
                        try { paneEl._onShow(opts); } catch (e) {}
                    }
                }
            });
        }

        var navBar = E('div', {
            style: 'display: flex; gap: 7px; flex-wrap: wrap; margin-bottom: 12px; padding-bottom: 10px; border-bottom: 1.5px solid #e2e8f0;'
        });

        tabButtons.forEach(function(b) {
            var isInit = (b.key === initialTab);
            var btnAttrs = {
                id: b.id,
                class: 'btn',
                style: 'display: flex; align-items: center; gap: 6px; padding: 7px 14px; font-weight: 750; font-size: 13px; border-radius: 8px; border: 1.5px solid ' + (isInit ? '#2563eb' : '#cbd5e1') + '; cursor: pointer; transition: all 0.2s; background: ' + (isInit ? '#2563eb' : '#ffffff') + '; color: ' + (isInit ? '#ffffff' : '#334155') + ';',
                click: function() { switchSubTab(b.key); }
            };
            var btn = (b.key === 'ota')
                ? E('button', btnAttrs, [ E('span', { style: 'font-size: 15px;' }, [ b.icon ]), b.title, otaBadgeEl ])
                : E('button', btnAttrs, [ E('span', { style: 'font-size: 15px;' }, [ b.icon ]), b.title ]);
            tabBtnEls[b.key] = btn;
            navBar.appendChild(btn);
            if (tabPanes[b.key] && tabPanes[b.key].style) {
                tabPanes[b.key].style.display = isInit ? 'block' : 'none';
            }
        });

        function showUpdate(otaStatus) {
            var otaState = otaStatus && otaStatus.state || {};
            var hasAppUpd = !!(otaState.app && otaState.app.update_available);
            var hasRomUpd = !!(otaState.rom && otaState.rom.update_available);
            var updCount = (hasAppUpd ? 1 : 0) + (hasRomUpd ? 1 : 0);
            if (updCount > 0) {
                var updParts = [
                    hasAppUpd ? ('App ' + otaState.app.latest) : '',
                    hasRomUpd ? ('ROM ' + otaState.rom.latest_version) : ''
                ].filter(Boolean);
                var updTip = 'Có bản cập nhật mới: ' + updParts.join(' • ');
                otaBadgeTxt.textContent = updCount + ' mới';
                otaBadgeEl.style.display = 'inline-flex';
                otaBadgeEl.title = updTip;
                if (tabBtnEls.ota) tabBtnEls.ota.title = updTip;
            } else {
                otaBadgeEl.style.display = 'none';
                otaBadgeEl.title = '';
                if (tabBtnEls.ota) tabBtnEls.ota.title = '';
            }
        }

        var rootChildren = [navBar];
        tabButtons.forEach(function(b) {
            if (tabPanes[b.key]) rootChildren.push(tabPanes[b.key]);
        });
        var root = E('div', { class: 'cbi-map', style: 'padding: 4px 0 10px;' }, rootChildren);
        setTimeout(function() {
            if (!root.isConnected) return;
            if (currentMainTab === 'mesh' && tabPanes.mesh && typeof tabPanes.mesh._onShow === 'function') {
                try { tabPanes.mesh._onShow({ inlineDefault: true }); } catch (e) {}
            }
            if (hasRf && hasLocalModem) loadRf();
            withTimeout(Promise.resolve().then(callOtaStatus), 3500, {}).then(function(status) {
                if (root.isConnected) showUpdate(status);
            });
        }, 0);
        return root;
    },

    handleSaveApply: null,
    handleSave: null,
    handleReset: null
});
// [/VERIFIED-GOLDEN]
