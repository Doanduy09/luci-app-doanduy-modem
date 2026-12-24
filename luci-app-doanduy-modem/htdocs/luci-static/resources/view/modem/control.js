// [VERIFIED-GOLDEN: part4-luci-view-modem-control-shell-v250 | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
// Modular Master Shell for DOANDUY 5G Modem, SMS, RF, AI Sentinel & SmartHome Suite
// Tab Modules: doanduy/tab_sms.js | doanduy/tab_modem.js | doanduy/tab_sentinel.js | doanduy/smarthome.js
'use strict';
'require view';
'require rpc';
'require doanduy.tab_sms as tabSms';
'require doanduy.tab_modem as tabModem';
'require doanduy.tab_sentinel as tabSentinel';
'require doanduy.smarthome as smarthome';
'require doanduy.tab_mesh as tabMesh';
'require doanduy.tab_mwan as tabMwan';
'require doanduy.tab_ota as tabOta';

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

return view.extend({
    title: _('Tiện Ích 5G & Quản Trị Modem'),

    load: function() {
        return Promise.all([
            withTimeout(callSMSInfo(), 8500, {}),
            withTimeout(callGetPorts(), 8500, {}),
            withTimeout(callSimGetState(), 6500, {})
        ]);
    },

    render: function(data) {
        var smsRes         = data[0] || {};
        var portsData      = data[1] || {};
        var cellRes        = {};
        var simMgrData     = data[2] || {};
        var missingPort = 'Chưa tìm thấy cổng AT';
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

        var currentMainTab = 'modem_sim';
        var currentSubTab = 'sms';
        var subBtnSms = null;
        var subBtnRf = null;
        var smsPaneNode = null;
        var modemPaneNode = null;

        function switchModemSubTab(subKey) {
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

        smsPaneNode = tabSms.renderPane(sharedCtx);
        function deferredPane(module, loadData, visible) {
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
                    pane = module.renderPane(sharedCtx);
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
            if (!rfReady) {
                rfReady = withTimeout(Promise.resolve().then(callRfStatus), 8500, {}).then(function(status) {
                    if (!root.isConnected) return;
                    sharedCtx.rfStatus = status;
                    if (activePort === missingPort && status.at_probe_ok === true &&
                        typeof status.at_port === 'string' && status.at_port.indexOf('/dev/') === 0)
                        sharedCtx.setActivePort(status.at_port);
                    // The SMS summary was rendered before RF became available.
                    if (status.imei && smsPaneNode.querySelectorAll)
                        smsPaneNode.querySelectorAll('span').forEach(function(el) {
                            if (el.textContent === 'IMEI: Chưa đọc IMEI')
                                el.textContent = 'IMEI: ' + status.imei;
                        });
                });
            }
            return rfReady;
        }
        modemPaneNode = deferredPane(tabModem, loadRf, function() {
            return currentMainTab === 'modem_sim' && currentSubTab === 'rf';
        });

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

        subBtnSms = E('button', {
            type: 'button',
            class: 'btn',
            style: 'padding: 7px 14px; font-weight: 750; font-size: 13px; border-radius: 7px; border: none; cursor: pointer; background: #2563eb; color: #ffffff;',
            click: function() { switchModemSubTab('sms'); }
        }, '📬 SIM & Tin Nhắn SMS');

        subBtnRf = E('button', {
            type: 'button',
            class: 'btn',
            style: 'padding: 7px 14px; font-weight: 750; font-size: 13px; border-radius: 7px; border: none; cursor: pointer; background: transparent; color: #475569;',
            click: function() { switchModemSubTab('rf'); }
        }, '📶 Modem 5G, Băng Tần & Lệnh AT');

        var mergedModemSimPane = E('div', {
            class: 'cbi-section',
            style: 'display: block; padding: 18px 20px; background: #ffffff; border-radius: 10px; border: 1px solid #e2e8f0;'
        }, [
            E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 10px; border-bottom: 1px solid #f1f5f9; padding-bottom: 12px; margin-bottom: 14px;' }, [
                E('h3', { style: 'margin: 0; font-size: 17.5px; font-weight: 800; color: #1e293b;' }, '📶 Quản Lý SIM, SMS & Modem 5G'),
                E('div', { style: 'display: inline-flex; gap: 4px; padding: 3px; background: #f1f5f9; border-radius: 9px; border: 1px solid #e2e8f0; flex-wrap: wrap;' }, [
                    subBtnSms,
                    subBtnRf
                ])
            ]),
            smsPaneNode,
            modemPaneNode
        ]);
        mergedModemSimPane._onShow = function() {
            if (currentSubTab === 'rf' && modemPaneNode && typeof modemPaneNode._onShow === 'function') {
                try { modemPaneNode._onShow(); } catch (e) {}
            }
        };

        var tabButtons = [
            { id: 'tab-btn-modem-sim', key: 'modem_sim', icon: '📶', title: 'SIM, SMS & Modem 5G' },
            { id: 'tab-btn-mwan',      key: 'mwan',      icon: '🚀', title: 'Gộp Băng Thông' },
            { id: 'tab-btn-mesh',      key: 'mesh',      icon: '🌐', title: 'Auto-Mesh Đa Chip' },
            { id: 'tab-btn-sentinel',  key: 'sentinel',  icon: '🤖', title: 'Telegram, AI & Từ Xa' },
            { id: 'tab-btn-smarthome', key: 'smarthome', icon: '🏠', title: 'Thiết Bị Điều Khiển Nhà' },
            { id: 'tab-btn-ota',       key: 'ota',       icon: '🔄', title: 'Cập Nhật OTA' }
        ];

        var tabPanes = {
            modem_sim: mergedModemSimPane,
            mwan:      tabMwan.renderPane(sharedCtx),
            mesh:      tabMesh.renderPane(sharedCtx),
            sentinel:  deferredPane(tabSentinel, loadSentinel, function() { return currentMainTab === 'sentinel'; }),
            smarthome: smarthome.renderPane(),
            ota:       tabOta.renderPane(sharedCtx)
        };

        function switchSubTab(targetKey) {
            if (targetKey === 'sms') { switchModemSubTab('sms'); return; }
            if (targetKey === 'modem') { switchModemSubTab('rf'); return; }
            currentMainTab = targetKey;
            tabButtons.forEach(function(b) {
                var btnEl = document.getElementById(b.id);
                var paneEl = tabPanes[b.key];
                if (btnEl && paneEl) {
                    var act = (b.key === targetKey);
                    btnEl.style.background  = act ? '#2563eb' : '#ffffff';
                    btnEl.style.color       = act ? '#ffffff' : '#334155';
                    btnEl.style.borderColor = act ? '#2563eb' : '#cbd5e1';
                    paneEl.style.display    = act ? 'block' : 'none';
                    if (act && typeof paneEl._onShow === 'function') {
                        try { paneEl._onShow(); } catch (e) {}
                    }
                }
            });
        }

        var navBar = E('div', {
            style: 'display: flex; gap: 8px; flex-wrap: wrap; margin-bottom: 20px; padding-bottom: 12px; border-bottom: 2px solid #e2e8f0;'
        });

        tabButtons.forEach(function(b, idx) {
            var isFirst = (idx === 0);
            var btn = E('button', {
                id: b.id,
                class: 'btn',
                style: 'display: flex; align-items: center; gap: 6px; padding: 9px 18px; font-weight: 750; font-size: 13.5px; border-radius: 8px; border: 1.5px solid ' + (isFirst ? '#2563eb' : '#cbd5e1') + '; cursor: pointer; transition: all 0.2s; background: ' + (isFirst ? '#2563eb' : '#ffffff') + '; color: ' + (isFirst ? '#ffffff' : '#334155') + ';',
                click: function() { switchSubTab(b.key); }
            }, [ E('span', { style: 'font-size: 16px;' }, [ b.icon ]), b.title ]);
            navBar.appendChild(btn);
        });

        var banner = E('div');
        function showUpdate(otaStatus) {
            var otaState = otaStatus && otaStatus.state || {};
            var hasAppUpd = !!(otaState.app && otaState.app.update_available);
            var hasRomUpd = !!(otaState.rom && otaState.rom.update_available);
            var otaTopBanner = (hasAppUpd || hasRomUpd) ? E('div', {
                style: 'margin-bottom: 12px; padding: 10px 14px; border-radius: 8px; border: 1px solid #f59e0b; background: #fffbeb; display: flex; justify-content: space-between; align-items: center; gap: 10px; flex-wrap: wrap;'
            }, [
                E('span', { style: 'font-weight: 700; color: #92400e; font-size: 13px;' }, [
                    '🔔 Có bản cập nhật mới: ' + [hasAppUpd ? ('App ' + otaState.app.latest) : '', hasRomUpd ? ('ROM ' + otaState.rom.latest_version) : ''].filter(Boolean).join(' • ')
                ]),
                E('button', {
                    class: 'btn cbi-button-apply',
                    click: function() { switchSubTab('ota'); }
                }, '🔄 Mở trang Cập Nhật OTA')
            ]) : E('span');
            banner.appendChild(otaTopBanner);
        }

        var root = E('div', { class: 'cbi-map', style: 'padding: 10px 0;' }, [
            banner,
            navBar,
            tabPanes.modem_sim,
            tabPanes.mwan,
            tabPanes.mesh,
            tabPanes.sentinel,
            tabPanes.smarthome,
            tabPanes.ota
        ]);
        // Start after render so LuCI cannot batch these with the initial SMS requests.
        setTimeout(function() {
            if (!root.isConnected) return;
            loadRf();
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
