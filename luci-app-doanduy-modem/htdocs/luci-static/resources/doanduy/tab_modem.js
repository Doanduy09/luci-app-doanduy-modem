// [VERIFIED-GOLDEN: luci-mod-tab-modem-v251 | 2026-12-12 | DO NOT MODIFY UNLESS TARGETED]
// Scenario 03 (Modem RF, Band & IMEI) — LuCI Tab 1B: Modem 5G, Khóa Băng Tần, Trạm BTS, IMEI & Lệnh AT
'use strict';
'require baseclass';
'require rpc';
'require ui';

var callGetPorts        = rpc.declare({ object: 'luci.sms-status', method: 'getAvailablePorts', params: ['iface', 'expected_card_id', 'port'], expect: { } });
var callSendAT          = rpc.declare({ object: 'luci.sms-status', method: 'sendAT', params: ['cmd', 'port', 'iface', 'expected_card_id', 'expected_gen_tag'] });
var callSetPort         = rpc.declare({ object: 'luci.sms-status', method: 'setCustomAtPort', params: ['port', 'iface', 'expected_card_id', 'expected_gen_tag'] });
var callSetBandLock     = rpc.declare({ object: 'luci.sms-status', method: 'setBandLock', params: ['mode', 'iface', 'expected_card_id', 'port', 'expected_gen_tag'] });
var callGetCellInfo     = rpc.declare({ object: 'luci.sms-status', method: 'getCellInfo', params: ['iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callGetNeighbours   = rpc.declare({ object: 'luci.sms-status', method: 'getNeighbours', params: ['iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callSetCellLock     = rpc.declare({ object: 'luci.sms-status', method: 'setCellLock', params: ['action', 'rat', 'pci', 'arfcn', 'scs', 'band', 'iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callGetBandState    = rpc.declare({ object: 'luci.sms-status', method: 'getBandState', params: ['iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callSetCustomBands  = rpc.declare({ object: 'luci.sms-status', method: 'setCustomBands', params: ['rat', 'lte_bands', 'nr_bands', 'nsa_nr_bands', 'iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callSetCard         = rpc.declare({ object: 'luci.sms-status', method: 'setCardMode', params: ['mode', 'iface_name', 'profile_id', 'device'], expect: { } });
var callRenameInterface = rpc.declare({ object: 'luci.sms-status', method: 'renameInterface', params: ['new_name'], expect: { } });
var callRotateModemIP   = rpc.declare({ object: 'luci.sms-status', method: 'rotateModemIP', params: ['iface'], expect: { } });
var callGetDialerState  = rpc.declare({ object: 'luci.sms-status', method: 'getDialerState', params: ['iface'], expect: { } });
var callGetUsbMode      = rpc.declare({ object: 'luci.sms-status', method: 'getUsbMode', params: ['iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callSetUsbMode      = rpc.declare({ object: 'luci.sms-status', method: 'setUsbMode', params: ['mode', 'confirm', 'iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callSwitchSimSlot   = rpc.declare({ object: 'luci.sms-status', method: 'switchSimSlot', params: ['slot', 'iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callSendUSSD        = rpc.declare({ object: 'luci.sms-status', method: 'sendUSSD', params: ['code', 'action', 'iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callGetPowerCaps    = rpc.declare({ object: 'luci.sms-status', method: 'getPowerCaps', params: ['iface', 'expected_card_id', 'port'], expect: { } });
var callHardPowerCycle  = rpc.declare({ object: 'luci.sms-status', method: 'hardPowerCycleModem', params: ['confirm', 'ack_shared_slots', 'iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callRunAtPreset     = rpc.declare({ object: 'luci.sms-status', method: 'runAtPreset', params: ['preset_id', 'iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callGet5gLan        = rpc.declare({ object: 'luci.sms-status', method: 'get5gLan', params: ['iface', 'expected_card_id', 'port'], expect: { } });
var callSet5gLan        = rpc.declare({ object: 'luci.sms-status', method: 'set5gLan', params: ['enabled', 'iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callGetEsimState      = rpc.declare({ object: 'luci.sms-status', method: 'getEsimState', params: ['iface', 'expected_card_id', 'port'], expect: { } });
var callGetTrafficQuota   = rpc.declare({ object: 'luci.sms-status', method: 'getTrafficQuota', params: ['iface'], expect: { } });
var callSaveSmartSimQuota = rpc.declare({ object: 'luci.sms-status', method: 'saveSmartSimQuota', params: ['iface', 'auto_sim_failover', 'primary_sim', 'failover_min', 'failback_min', 'switch_on_quota', 'daily_limit_mb', 'monthly_limit_mb', 'alert_pct', 'tg_alert'], expect: { } });
var callResetTrafficQuota = rpc.declare({ object: 'luci.sms-status', method: 'resetTrafficQuota', params: ['iface', 'scope'], expect: { } });
var callRunNetDiag        = rpc.declare({ object: 'luci.sms-status', method: 'runNetDiag', params: ['iface'], expect: { } });
var callGetGnssInfo       = rpc.declare({ object: 'luci.sms-status', method: 'getGnssInfo', params: ['iface', 'expected_card_id', 'port'], expect: { } });
var callSetGnssState      = rpc.declare({ object: 'luci.sms-status', method: 'setGnssState', params: ['enabled', 'iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callSoftBusRebind     = rpc.declare({ object: 'luci.sms-status', method: 'softBusRebind', params: ['iface', 'expected_card_id', 'port', 'expected_gen_tag'], expect: { } });
var callGetCardNetConfig  = rpc.declare({ object: 'luci.sms-status', method: 'getCardNetConfig', params: ['iface'], expect: { } });
var callSaveCardNetConfig = rpc.declare({ object: 'luci.sms-status', method: 'saveCardNetConfig', params: ['iface', 'apn', 'pdptype', 'mtu'], expect: { } });
var callGetRfStatus       = rpc.declare({ object: 'doanduy.rf', method: 'getStatus', params: ['iface', 'port'], expect: { } });
var callChangeIMEI        = rpc.declare({ object: 'doanduy.rf', method: 'changeIMEI', params: ['imei', 'brand', 'expected_card_id', 'iface', 'port'] });
var callRestoreIMEI       = rpc.declare({ object: 'doanduy.rf', method: 'restoreIMEI', params: ['expected_card_id', 'confirm_legacy_card', 'confirm_legacy_imei', 'iface'], expect: { } });
var callSetTTL            = rpc.declare({ object: 'doanduy.rf', method: 'setTTL', params: ['ttl'] });

return baseclass.extend({
    renderPane: function(ctx) {
        var smsRes = ctx.smsRes || {};
        var portsData = ctx.portsData || {};
        var cellRes = ctx.cellRes || {};
        var rfStatus = ctx.rfStatus || {};
        var activePort = ctx.getActivePort();
        var hasDialer = !(ctx && ctx.capabilities && ctx.capabilities.dialer === false);

        // ---------------- TAB 2: MODEM 5G & BĂNG TẦN ----------------
        // 1. Đổi TTL Né Bóp Băng Thông
        var ttlInput = E('input', { type: 'number', class: 'cbi-input-text', value: String((rfStatus && rfStatus.ttl !== undefined && rfStatus.ttl !== null && rfStatus.ttl !== '') ? rfStatus.ttl : 65), style: 'width: 80px; height: 36px; text-align: center; font-weight: 800; border-radius: 6px;' });
        var saveTtlBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-weight: 750; font-size: 12.5px; padding: 6px 16px; border-radius: 6px;',
            click: function() {
                var parsed = parseInt(ttlInput.value, 10);
                var v = isNaN(parsed) ? 65 : parsed;
                saveTtlBtn.textContent = '⏳ Đang đổi...';
                callSetTTL(v).then(function(res) {
                    saveTtlBtn.textContent = '🚀 Đổi TTL';
                    if (res && res.success === false) {
                        ui.addNotification(null, E('p', [String(res.message || '❌ Đổi TTL thất bại!')]), 'danger');
                    } else {
                        ui.addNotification(null, E('p', [String((res && res.message) || ('✅ Đã đổi TTL sang ' + v + ' thành công!'))]), 'info');
                    }
                }).catch(function(err) {
                    saveTtlBtn.textContent = '🚀 Đổi TTL';
                    ui.addNotification(null, E('p', ['❌ Lỗi: ' + err]), 'error');
                });
            }
        }, '🚀 Đổi TTL');

        var ttlSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; background: #fafafa;' }, [
            E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 8px; color: #1e293b;' }, '⚡ Đổi TTL Né Bóp Băng Thông Hotspot:'),
            E('div', { style: 'display: flex; align-items: center; gap: 10px; flex-wrap: wrap;' }, [
                ttlInput,
                saveTtlBtn,
                E('span', { style: 'font-size: 12px; color: #64748b;' }, '• Mặc định: 65')
            ])
        ]);

        // 3. Giao thức Interface Modem (hỗ trợ tự động quét lsusb & USB/PCIe descriptors cho Card WWAN 4G/5G)
        function formatLsusbProtoLabel(recProto, dialMode) {
            var rp = String(recProto || '').toLowerCase();
            var dm = String(dialMode || '').toLowerCase();
            if (rp === 'mbim') return 'MBIM (' + (dm === 'mtk_pcie' ? 'PCIe T7xx MBIM' : 'CDC-MBIM 4G/5G') + ')';
            if (rp === 'xmm') return 'Intel XMM (' + (dm === 'xmm_pcie' ? 'PCIe iosm' : 'USB NCM + ttyACM') + ')';
            if (rp === 'dhcp') return 'DHCP (' + (dm === 'hostless_dhcp' ? '4G Hostless ECM/RNDIS/HiLink' : '4G AT + ECM/RNDIS/NCM') + ')';
            if (rp === 'qmi') return 'QMI (Qualcomm QMI / MHI)';
            if (rp === 'modemmanager') return 'ModemManager (4G Serial TTY)';
            if (rp === 'usbmode_switch') return 'USB CD-ROM (Cần usbmode -s)';
            return rp || 'Auto';
        }
        function renderLsusbBannerText(lsObj) {
            if (!lsObj || lsObj.detected !== true) {
                return '🔎 Quét lsusb / PCIe: Chưa phát hiện card WWAN 4G/5G (hoặc đang khởi tạo bus)';
            }
            var parts = [];
            if (lsObj.gen) parts.push('[' + lsObj.gen + ']');
            if (lsObj.vid_pid) parts.push(lsObj.vid_pid);
            if (lsObj.desc) parts.push(lsObj.desc);
            if (lsObj.slot) parts.push(lsObj.slot);
            if (lsObj.driver) parts.push('drv: ' + lsObj.driver);
            if (lsObj.netdev) parts.push('net: ' + lsObj.netdev);
            return '🔎 Quét lsusb: ' + parts.join(' · ') + ' → Khuyến nghị: ' + formatLsusbProtoLabel(lsObj.rec_proto, lsObj.dial_mode);
        }
        var lsusbBannerEl = E('div', {
            style: 'font-size: 12px; font-weight: 700; color: #0f766e; background: #f0fdfa; border: 1px solid #99f6e4; border-radius: 6px; padding: 6px 10px; margin-bottom: 8px; font-family: monospace;'
        }, [renderLsusbBannerText(portsData && portsData.lsusb_wwan)]);

        var ifaceOptions = [
            E('option', { value: 'auto_lsusb|auto' }, '🔍 Tự Động Quét lsusb & Áp Đúng Proto Theo Card (4G/5G: MBIM · XMM · DHCP · MM · QMI)')
        ];
        if (hasDialer) {
            ifaceOptions.push(
                E('option', { value: 'wwan_smart|auto' }, '⭐ WWAN Smart Tự Động (Tất Cả Modem 4G/5G, L860-GL XMM, PCIe, USB, Điện thoại)'),
                E('option', { value: 'duydoan_mbim|auto' }, '4G/5G MBIM Thông Minh (Sierra EM7455/EM919x · Dell DW5821e · Fibocom · Telit)')
            );
        }
        ifaceOptions.push(E('option', { value: 'xmm|auto' }, '4G LTE-A Intel XMM (Fibocom L860-GL / L850-GL / L830-EB · ttyACM + NCM)'));
        if (hasDialer) {
            ifaceOptions.push(
                E('option', { value: 'duydoan_dhcp|auto' }, '4G DHCP Thông Minh (ECM / RNDIS / HiLink / Quectel EC200 / Huawei / ZTE)'),
                E('option', { value: 'duydoan_qmi|auto' }, '4G/5G QMI Thông Minh (Quectel EC25/EP06/RM500Q/RM520N · SIMCom)')
            );
        }
        ifaceOptions.push(
            E('option', { value: 'xmm|wwan0' }, 'Fibocom FM350-GL 5G USB (proto: xmm / wwan0)'),
            E('option', { value: 'quectel|wwan0' }, 'Quectel RM500Q / RM520N (proto: quectel / wwan0)'),
            E('option', { value: 'mbim|auto' }, 'MBIM Gốc OpenWrt (proto: mbim / tự tìm cdc-wdm đúng khe)'),
            E('option', { value: 'qmi|auto' }, 'QMI Gốc OpenWrt (proto: qmi / tự tìm cdc-wdm đúng khe)'),
            E('option', { value: 'modemmanager|auto' }, 'ModemManager 4G/5G (proto: modemmanager / gắn sysfs tự động)'),
            E('option', { value: 'ecm|auto' }, 'ECM / DHCP Gốc OpenWrt (proto: dhcp / tự tìm usb0/eth1/wwan0 đúng khe)'),
            E('option', { value: 'rndis|auto' }, 'RNDIS / Tethering USB Gốc (proto: dhcp / tự tìm rndis0/usb0 đúng khe)')
        );
        var ifaceSelect = E('select', { class: 'cbi-input-select', style: 'width: 100%; max-width: 440px; height: 38px; font-weight: 700; border-radius: 6px;' }, ifaceOptions);
        (function hydrateIfaceSelect() {
            var ap = String((smsRes && smsRes.act_proto) || '').toLowerCase();
            var awp = String((smsRes && smsRes.act_wwan_proto) || 'auto').toLowerCase();
            var ad = String((smsRes && smsRes.act_device) || '').trim();
            var cand = '';
            if (ap === 'mbim') cand = 'mbim|auto';
            else if (ap === 'qmi') cand = 'qmi|auto';
            else if (ap === 'modemmanager') cand = 'modemmanager|auto';
            else if (ap === 'ncm') cand = 'xmm|auto';
            else if (ap === 'xmm') cand = (ad === 'wwan0') ? 'xmm|wwan0' : 'xmm|auto';
            else if (ap === 'quectel') cand = 'quectel|wwan0';
            else if (ap === 'dhcp') cand = 'ecm|auto';
            else if (ap === 'duydoan5g') {
                if (awp === 'mbim') cand = 'duydoan_mbim|auto';
                else if (awp === 'xmm') cand = (ad === 'wwan0') ? 'xmm|wwan0' : 'xmm|auto';
                else if (awp === 'dhcp') cand = 'duydoan_dhcp|auto';
                else if (awp === 'qmi') cand = 'duydoan_qmi|auto';
                else if (ad === 'wwan0') {
                    var mHint = String(((rfStatus && rfStatus.vendor) || '') + ' ' + ((rfStatus && rfStatus.model) || '')).toLowerCase();
                    cand = (mHint.indexOf('fibocom') !== -1 || mHint.indexOf('fm350') !== -1) ? 'xmm|wwan0' : 'quectel|wwan0';
                } else {
                    cand = 'wwan_smart|auto';
                }
            }
            if (cand) {
                for (var ii = 0; ii < ifaceSelect.options.length; ii++) {
                    if (ifaceSelect.options[ii].value === cand) {
                        ifaceSelect.value = cand;
                        break;
                    }
                }
            }
            if (!ifaceSelect.value && ifaceSelect.options.length > 0) {
                ifaceSelect.value = ifaceSelect.options[0].value;
            }
        })();

        var saveIfaceBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-weight: 750; font-size: 12.5px; padding: 6px 16px; border-radius: 6px;',
            click: function() {
                var p = ifaceSelect.value.split('|');
                saveIfaceBtn.disabled = true;
                saveIfaceBtn.textContent = '⏳ Đang áp dụng...';
                callSetCard(p[0], p[1], curIfaceName || 'duydoan_5g', '').then(function(res) {
                    saveIfaceBtn.disabled = false;
                    saveIfaceBtn.textContent = '🚀 Áp Dụng Interface';
                    var appliedOk = Boolean(res && res.success === true && res.handoff_ok !== false && res.handoff_status !== 'pending');
                    if (appliedOk) {
                        ui.addNotification(null, E('p', ['✅ ' + ((res && res.message) || ('Đã đổi giao thức interface sang ' + p[0] + ' (' + p[1] + ')!'))]), 'info');
                    } else if (res && (res.handoff_status === 'pending' || (res.committed === true && res.handoff_ok === false))) {
                        ui.addNotification(null, E('p', ['⚠️ ' + (res.message || ('Đã ghi cấu hình ' + p[0] + ' nhưng nạp lại netifd chưa hoàn tất (' + (res.handoff_status || 'pending') + ')!'))]), 'warning');
                    } else {
                        ui.addNotification(null, E('p', ['❌ ' + ((res && res.message) || ('Đổi giao thức interface sang ' + p[0] + ' thất bại!'))]), 'error');
                    }
                }).catch(function(err) {
                    saveIfaceBtn.disabled = false;
                    saveIfaceBtn.textContent = '🚀 Áp Dụng Interface';
                    ui.addNotification(null, E('p', ['❌ Lỗi: ' + err]), 'error');
                });
            }
        }, '🚀 Áp Dụng Interface');

        var ifaceSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; background: #fafafa;' }, [
            E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 8px; color: #1e293b;' }, '🌐 Giao Thức Interface Modem (Quét lsusb 4G/5G):'),
            lsusbBannerEl,
            E('div', { style: 'display: flex; align-items: center; gap: 10px; flex-wrap: wrap;' }, [
                ifaceSelect,
                saveIfaceBtn
            ]),
            E('div', { style: 'font-size: 12px; color: #64748b; margin-top: 6px;' }, '• Card 4G tự phân loại theo lsusb & driver: MBIM (Sierra/Dell/Fibocom), Intel XMM (L860/L850/L830), DHCP (ECM/RNDIS/HiLink), ModemManager & QMI')
        ]);

        // 3.1. Đổi Tên Giao Diện WAN / Modem
        var curIfaceName = (smsRes && smsRes.act_iface) ? smsRes.act_iface : 'duydoan_5g';
        var ifaceNameInput = E('input', {
            type: 'text',
            class: 'cbi-input-text',
            value: curIfaceName,
            placeholder: 'duydoan_5g',
            style: 'width: 220px; height: 38px; font-weight: 800; border-radius: 6px; font-size: 13.5px;'
        });

        var saveIfaceNameBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-weight: 750; font-size: 12.5px; padding: 6px 16px; border-radius: 6px;',
            click: function() {
                var newName = ifaceNameInput.value.trim();
                if (!newName || !/^[a-zA-Z0-9_-]+$/.test(newName)) {
                    alert('Tên interface không hợp lệ (chỉ gồm chữ cái, số, gạch dưới hoặc gạch ngang)!');
                    return;
                }
                saveIfaceNameBtn.textContent = '⏳ Đang lưu...';
                callRenameInterface(newName).then(function(res) {
                    saveIfaceNameBtn.textContent = '💾 Đổi Tên Interface';
                    if (res && res.success === false) {
                        ui.addNotification(null, E('p', ['❌ ' + (res.message || 'Đổi tên interface thất bại!')]), 'error');
                        return;
                    }
                    ui.addNotification(null, E('p', ['✅ Đã đổi tên interface thành [' + newName + '] và đồng bộ Firewall WAN thành công!']), 'info');
                    setTimeout(function() { location.reload(); }, 1500);
                }).catch(function(err) {
                    saveIfaceNameBtn.textContent = '💾 Đổi Tên Interface';
                    ui.addNotification(null, E('p', ['❌ Lỗi: ' + err]), 'error');
                });
            }
        }, '💾 Đổi Tên Interface');

        var ifaceNameSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; background: #fafafa;' }, [
            E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 8px; color: #1e293b;' }, '🏷️ Tùy Chỉnh Tên Interface WAN Modem:'),
            E('div', { style: 'display: flex; align-items: center; gap: 10px; flex-wrap: wrap;' }, [
                ifaceNameInput,
                saveIfaceNameBtn,
                E('span', { style: 'font-size: 12px; color: #64748b;' }, '• Mặc định: duydoan_5g')
            ])
        ]);

        var pwRedirectBanner = E('div', {
            style: 'border: 1px solid #dbeafe; border-radius: 8px; padding: 10px 14px; background: #f8fafc; margin-top: 14px; display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px;'
        }, [
            E('span', { style: 'font-size: 12.5px; color: #334155; font-weight: 650;' }, '🛡️ PassWall 2 / Auto-Proxy Hub đã được gom gọn về 1 vị trí duy nhất tại tab Gộp Băng Thông.'),
            E('button', {
                class: 'btn cbi-button',
                style: 'font-size: 12px; font-weight: 750; padding: 4px 12px; border-radius: 6px; background: #eff6ff; color: #1d4ed8; border: 1px solid #bfdbfe;',
                click: function() {
                    if (ctx && typeof ctx.switchTab === 'function') ctx.switchTab('mwan');
                }
            }, '🚀 Mở Gộp Băng Thông & Proxy →')
        ]);

        // 4. Cổng AT Modem (khóa theo danh tính card WWAN & thẩm định ATI thực tế)
        var portsMetaMap = {};
        var initialVerifiedMeta = null;
        if (portsData && Array.isArray(portsData.ports_meta)) {
            portsData.ports_meta.forEach(function(m) {
                if (m && m.port) {
                    portsMetaMap[m.port] = m;
                    if (!initialVerifiedMeta && m.ati_ok === true) initialVerifiedMeta = m;
                }
            });
        }
        var savedActivePort = activePort;
        var initialSavedInvalid = (savedActivePort.indexOf('/dev/') !== 0)
            || (portsMetaMap[savedActivePort] && portsMetaMap[savedActivePort].ati_ok === false && !(rfStatus && rfStatus.at_probe_ok === true && rfStatus.at_port === savedActivePort));
        if (initialSavedInvalid) {
            var upgradedPort = (rfStatus && rfStatus.at_probe_ok === true && rfStatus.at_port && rfStatus.at_port.indexOf('/dev/') === 0)
                ? rfStatus.at_port
                : (initialVerifiedMeta && initialVerifiedMeta.port)
                    ? initialVerifiedMeta.port
                    : ((portsData && portsData.current_port && portsData.current_port.indexOf('/dev/') === 0 && !(portsMetaMap[portsData.current_port] && portsMetaMap[portsData.current_port].ati_ok === false)) ? portsData.current_port : '');
            if (upgradedPort) {
                savedActivePort = upgradedPort;
                activePort = upgradedPort;
                if (typeof ctx.setActivePort === 'function') ctx.setActivePort(upgradedPort);
            }
        }
        var activePortDisplay = E('span', { style: 'font-weight: 800; color: #166534; font-family: monospace;' }, [savedActivePort]);
        var currentCardId = (rfStatus && rfStatus.card_id) || (portsData && portsData.card_id) || (smsRes && smsRes.card_id) || '';
        var currentCardModel = (rfStatus && rfStatus.model) || (initialVerifiedMeta && initialVerifiedMeta.model) || '';
        var selectedIface = curIfaceName || '';
        var selectedCardId = currentCardId || '';
        var selectedGenTag = (portsData && portsData.gen_tag) || (rfStatus && rfStatus.gen_tag) || '';
        var cardSwitchSeq = 0;
        var cardSelectorWrap = E('div', { style: 'display: none; align-items: center; gap: 8px; flex-wrap: wrap; margin-top: 6px;' });
        var cardSelectorEl = E('select', {
            class: 'cbi-input-select',
            style: 'height: 32px; font-size: 12px; font-weight: 700; border-radius: 6px; min-width: 240px;'
        });
        cardSelectorWrap.appendChild(E('span', { style: 'font-size: 12px; font-weight: 750; color: #0f172a;' }, '🗂️ Chọn Card Modem:'));
        cardSelectorWrap.appendChild(cardSelectorEl);
        var dialerStateBadge = E('div', {
            style: 'display: inline-block; margin-top: 6px; padding: 3px 9px; border-radius: 999px; font-size: 11.5px; font-weight: 700; background: #e0f2fe; color: #075985; border: 1px solid #bae6fd;'
        }, '🧭 Smart Dialer: đang tải trạng thái...');
        function renderModemSelector(modemsList) {
            if (!Array.isArray(modemsList) || modemsList.length === 0) {
                cardSelectorWrap.style.display = 'none';
                return;
            }
            while (cardSelectorEl.firstChild) cardSelectorEl.removeChild(cardSelectorEl.firstChild);
            modemsList.forEach(function(m, idx) {
                var val = (m.iface || '') + '|' + (m.card_id || '') + '|' + (m.at_port || '') + '|' + (m.gen_tag || '');
                var label = '#' + (idx + 1) + ' ' + (m.desc || m.vendor || 'Modem') +
                    (m.iface ? (' [' + m.iface + ']') : '') +
                    (m.slot ? (' · ' + m.slot) : '') +
                    (m.at_port ? (' · ' + m.at_port) : '');
                var opt = E('option', { value: val }, label);
                if ((selectedCardId && m.card_id === selectedCardId) || (selectedIface && m.iface === selectedIface)) {
                    opt.selected = true;
                }
                cardSelectorEl.appendChild(opt);
            });
            cardSelectorWrap.style.display = (modemsList.length >= 2) ? 'flex' : 'none';
        }
        function refreshDialerStateBadge(ifName) {
            if (!hasDialer) {
                dialerStateBadge.textContent = '🧭 Không dùng trình quay số DoanDuy · SMS & Mục ATI (AT) hoạt động độc lập';
                return;
            }
            var mySeq = cardSwitchSeq;
            callGetDialerState(ifName || selectedIface || '').then(function(r) {
                if (mySeq !== cardSwitchSeq) return;
                if (!r || !r.state) {
                    dialerStateBadge.textContent = '🧭 Smart Dialer: chưa có dữ liệu trạng thái (' + (ifName || selectedIface || 'auto') + ')';
                    return;
                }
                var st = r.state;
                var parts = ['🧭 ' + (st.phase || 'UNKNOWN')];
                if (st.reason && st.reason !== 'ok') parts.push('lý do: ' + st.reason);
                if (st.mode) parts.push('mode: ' + st.mode);
                if (st.qmap_mux) parts.push('QMAP mux=' + st.qmap_mux);
                parts.push('Auto-APN: ' + (st.auto_apn ? 'BẬT' : 'TẮT'));
                if (st.fallback_switches > 0) parts.push('fallback: ' + st.fallback_switches + '/2');
                dialerStateBadge.textContent = parts.join(' • ');
            }).catch(function() {
                if (mySeq !== cardSwitchSeq) return;
                dialerStateBadge.textContent = '🧭 Smart Dialer: không đọc được telemetry';
            });
        }
        cardSelectorEl.addEventListener('change', function() {
            var parts = String(cardSelectorEl.value || '').split('|');
            cardSwitchSeq++;
            if (typeof cellReqGen === 'number') cellReqGen++;
            if (typeof aimActive !== 'undefined' && aimActive && typeof stopAiming === 'function') stopAiming();
            if (typeof lastCellData !== 'undefined') lastCellData = null;
            if (typeof neighbourBox !== 'undefined' && neighbourBox) neighbourBox.innerHTML = '';
            if (typeof scanNbrBtn !== 'undefined' && scanNbrBtn) { scanNbrBtn.disabled = false; scanNbrBtn.textContent = '🔍 Quét Trạm Lân Cận'; }
            selectedIface = parts[0] || '';
            selectedCardId = parts[1] || '';
            selectedGenTag = parts[3] || '';
            if (selectedCardId) currentCardId = selectedCardId;
            if (parts[2] && parts[2].indexOf('/dev/') === 0) {
                savedActivePort = parts[2];
                activePort = parts[2];
                if (activePortDisplay) activePortDisplay.textContent = savedActivePort;
                if (typeof ctx.setActivePort === 'function') ctx.setActivePort(savedActivePort);
            }
            cardIdentityEl.textContent = '🪪 Card WWAN: ' + (selectedCardId || 'Chưa xác định') + (selectedIface ? (' · ' + selectedIface) : '');
            refreshDialerStateBadge(selectedIface);
            if (typeof refreshSmartSimQuota === 'function') refreshSmartSimQuota();
            if (typeof refreshCardNetConfig === 'function') refreshCardNetConfig();
            if (typeof fetchCellSafe === 'function') fetchCellSafe();
        });
        if (portsData && Array.isArray(portsData.modems)) renderModemSelector(portsData.modems);
        var atProbeVerified = Boolean((rfStatus && rfStatus.at_probe_ok === true && rfStatus.at_port === savedActivePort) || (portsMetaMap[savedActivePort] && portsMetaMap[savedActivePort].ati_ok === true) || (portsData && portsData.current_port_ati_ok === true && portsData.current_port === savedActivePort));
        var cardIdentityEl = E('div', { style: 'font-size: 12px; color: #334155; font-family: monospace; margin-top: 3px;' }, [
            currentCardId
                ? ('🪪 Card WWAN: ' + (currentCardModel ? (currentCardModel + ' · ') : '') + currentCardId)
                : '🪪 Card WWAN: Chưa nhận diện được danh tính phần cứng (đang chờ AT/Sysfs)'
        ]);
        var headerStatusTitle = E('span', {}, [
            (savedActivePort.indexOf('/dev/') === -1)
                ? '🔴 Chưa tìm thấy cổng AT hợp lệ: '
                : (atProbeVerified ? '🟢 Cổng AT Đã Thẩm Định ATI: ' : '🟡 Cổng AT Chưa Xác Thực ATI: ')
        ]);
        var atPortSelect = E('select', {
            class: 'cbi-input-select',
            style: 'width: 420px; max-width: 100%; height: 38px; font-weight: 700; border-radius: 6px;'
        });
        var availablePorts = (portsData && ((portsData.ports && portsData.ports.length > 0) ? portsData.ports : portsData.available_ports)) || [];
        if ((!Array.isArray(availablePorts) || availablePorts.length === 0) && savedActivePort.indexOf('/dev/') === 0) {
            availablePorts = [savedActivePort];
        }
        if (savedActivePort.indexOf('/dev/') === 0 && availablePorts.indexOf(savedActivePort) === -1) {
            availablePorts.unshift(savedActivePort);
        }
        function formatPortLabel(p) {
            var meta = portsMetaMap[p];
            var label = p;
            if (meta) {
                var tags = [];
                if (meta.model) tags.push(meta.model);
                if (meta.ifnum) tags.push('if#' + meta.ifnum);
                if (meta.ati_ok) tags.push('ATI ✓');
                else if (meta.allowed === false) tags.push('Không phải AT (DM/NMEA)');
                else tags.push('Chưa phản hồi AT');
                label += ' (' + tags.join(' · ') + ')';
            } else {
                if (p === '/dev/ttyUSB3') label += ' (FM350-GL AT / PPP Quectel)';
                else if (p === '/dev/wwan0at0') label += ' (PCIe Fibocom FM350-GL / T700 wwan0at0)';
                else if (p === '/dev/mhi_DUN') label += ' (PCIe Qualcomm MHI / Foxconn)';
                else if (p === '/dev/ttyUSB2') label += ' (Quectel / SIMCOM / MeiG AT)';
                else if (p === '/dev/ttyUSB1') label += ' (FM350 AT Phụ / NMEA)';
                else if (p === '/dev/ttyUSB0') label += ' (Sierra EM919x AT / DM Log)';
                else if (p === '/dev/ttyFMI0') label += ' (PCIe Fibocom FM350-GL ttyFMI0)';
                else if (p === '/dev/ttyFMI1') label += ' (PCIe Fibocom FM350-GL ttyFMI1)';
                else if (p === '/dev/ttyACM2') label += ' (Fibocom L860-GL / L850-GL XMM AT Control)';
                else if (p === '/dev/ttyACM1') label += ' (Fibocom L860-GL / L850-GL XMM Aux)';
                else if (p === '/dev/ttyACM0') label += ' (Fibocom L860-GL / L850-GL XMM Data / AT)';
            }
            return label + (p === savedActivePort ? ' (Đang dùng)' : '');
        }
        function buildPortOption(p) {
            var attrs = { value: p };
            if (p === savedActivePort) attrs.selected = 'selected';
            var meta = portsMetaMap[p];
            if (meta && meta.allowed === false && p !== savedActivePort) attrs.disabled = 'disabled';
            return E('option', attrs, [formatPortLabel(p)]);
        }
        function syncPortSelectValue() {
            if (savedActivePort && savedActivePort.indexOf('/dev/') === 0) {
                atPortSelect.value = savedActivePort;
            }
        }
        function refreshPortOptionLabels() {
            for (var oi = 0; oi < atPortSelect.options.length; oi++) {
                var opt = atPortSelect.options[oi];
                opt.textContent = formatPortLabel(opt.value);
                opt.selected = (opt.value === savedActivePort);
            }
            syncPortSelectValue();
        }
        availablePorts.forEach(function(p) {
            atPortSelect.appendChild(buildPortOption(p));
        });
        syncPortSelectValue();
        var onRfModelChanged = null;
        function populatePortsFromResult(pdata, freshRf) {
            if (freshRf && typeof freshRf === 'object') {
                rfStatus = freshRf;
                ctx.rfStatus = freshRf;
                if (freshRf.model) currentCardModel = freshRf.model;
                if (freshRf.card_id) currentCardId = freshRf.card_id;
                if (freshRf.imei && !imeiInput.value) imeiInput.placeholder = 'IMEI hiện tại: ' + freshRf.imei;
            }
            if (pdata && typeof pdata === 'object') {
                portsData = pdata;
                ctx.portsData = pdata;
                if (Array.isArray(pdata.ports_meta)) {
                    pdata.ports_meta.forEach(function(m) {
                        if (m && m.port) portsMetaMap[m.port] = m;
                    });
                }
                if (pdata.lsusb_wwan) {
                    lsusbBannerEl.textContent = renderLsusbBannerText(pdata.lsusb_wwan);
                    if (!currentCardModel && pdata.lsusb_wwan.detected === true && pdata.lsusb_wwan.desc) {
                        currentCardModel = pdata.lsusb_wwan.desc;
                    }
                }
                if (!currentCardId && pdata.card_id) currentCardId = pdata.card_id;
                if (!selectedCardId && currentCardId) selectedCardId = currentCardId;
                if (Array.isArray(pdata.modems)) renderModemSelector(pdata.modems);
                var nextList = (pdata.ports && pdata.ports.length > 0) ? pdata.ports : (pdata.available_ports || []);
                var verifiedMeta = Array.isArray(pdata.ports_meta) ? pdata.ports_meta.find(function(m) { return m && m.ati_ok === true; }) : null;
                var curP = (freshRf && freshRf.at_probe_ok === true && freshRf.at_port && freshRf.at_port.indexOf('/dev/') === 0)
                    ? freshRf.at_port
                    : ((pdata.current_port && pdata.current_port.indexOf('/dev/') === 0)
                        ? pdata.current_port
                        : (verifiedMeta ? verifiedMeta.port : ''));
                if (curP) {
                    savedActivePort = curP;
                    activePort = curP;
                    ctx.setActivePort(curP);
                    if (activePortDisplay) activePortDisplay.textContent = curP;
                    if (nextList.indexOf(curP) === -1) nextList.unshift(curP);
                }
                if (nextList.length > 0) {
                    availablePorts = nextList;
                    while (atPortSelect.firstChild) atPortSelect.removeChild(atPortSelect.firstChild);
                    availablePorts.forEach(function(p) {
                        atPortSelect.appendChild(buildPortOption(p));
                    });
                }
            }
            var verifiedNow = Boolean((rfStatus && rfStatus.at_probe_ok === true && rfStatus.at_port === savedActivePort) || (portsMetaMap[savedActivePort] && portsMetaMap[savedActivePort].ati_ok === true));
            if (savedActivePort.indexOf('/dev/') === 0) {
                headerStatusTitle.textContent = verifiedNow ? '🟢 Cổng AT Đã Thẩm Định ATI: ' : '🟡 Cổng AT Chưa Xác Thực ATI: ';
            }
            if (currentCardId) {
                cardIdentityEl.textContent = '🪪 Card WWAN: ' + (currentCardModel ? (currentCardModel + ' · ') : '') + currentCardId;
            }
            refreshPortOptionLabels();
            if (typeof onRfModelChanged === 'function') onRfModelChanged();
        }
        if (availablePorts.length === 0 || (portsData && portsData._timed_out) || (rfStatus && rfStatus._timed_out)) {
            Promise.all([
                callGetPorts().catch(function() { return null; }),
                callGetRfStatus().catch(function() { return null; })
            ]).then(function(resArr) {
                populatePortsFromResult(resArr[0], resArr[1]);
            });
        }

        var savePortBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-weight: 750; font-size: 12.5px; padding: 6px 14px; border-radius: 6px;',
            click: function() {
                var prevPort = savedActivePort;
                var chosen = atPortSelect.value;
                if (!chosen || chosen.indexOf('/dev/') !== 0) {
                    ui.addNotification(null, E('p', ['❌ Chưa có cổng AT hợp lệ để lưu.']), 'error');
                    return;
                }
                savePortBtn.disabled = true;
                callSetPort(chosen, selectedIface || '', selectedCardId || '', selectedGenTag || '').then(function(res) {
                    savePortBtn.disabled = false;
                    if (!res || res.success !== true) {
                        atPortSelect.value = prevPort;
                        activePort = prevPort;
                        ctx.setActivePort(prevPort);
                        if (activePortDisplay) activePortDisplay.textContent = prevPort;
                        refreshPortOptionLabels();
                        ui.addNotification(null, E('p', ['❌ ' + ((res && res.message) || 'Lưu cổng AT thất bại!')]), 'error');
                        return;
                    }
                    savedActivePort = (typeof res.port === 'string' && res.port) ? res.port : chosen;
                    activePort = savedActivePort;
                    atPortSelect.value = savedActivePort;
                    ctx.setActivePort(savedActivePort);
                    if (activePortDisplay) activePortDisplay.textContent = savedActivePort;
                    headerStatusTitle.textContent = '🟢 Cổng AT Đã Thẩm Định ATI: ';
                    if (res.card_id) {
                        currentCardId = res.card_id;
                        cardIdentityEl.textContent = '🪪 Card WWAN: ' + (currentCardModel ? (currentCardModel + ' · ') : '') + currentCardId;
                    }
                    if (portsMetaMap[savedActivePort]) portsMetaMap[savedActivePort].ati_ok = true;
                    refreshPortOptionLabels();
                    callGetRfStatus().then(function(fresh) {
                        if (fresh && typeof fresh === 'object') {
                            rfStatus = fresh;
                            ctx.rfStatus = fresh;
                            if (fresh.model) currentCardModel = fresh.model;
                            if (fresh.card_id) currentCardId = fresh.card_id;
                            if (currentCardId) cardIdentityEl.textContent = '🪪 Card WWAN: ' + (currentCardModel ? (currentCardModel + ' · ') : '') + currentCardId;
                            if (fresh.imei && !imeiInput.value) imeiInput.placeholder = 'IMEI hiện tại: ' + fresh.imei;
                            if (typeof onRfModelChanged === 'function') onRfModelChanged();
                        }
                    }).catch(function() {});
                    ui.addNotification(null, E('p', ['✅ ' + (res.message || ('Đã thẩm định ATI & ghim cổng ' + savedActivePort + ' theo card WWAN!'))]), 'info');
                }).catch(function(err) {
                    savePortBtn.disabled = false;
                    atPortSelect.value = prevPort;
                    activePort = prevPort;
                    ctx.setActivePort(prevPort);
                    if (activePortDisplay) activePortDisplay.textContent = prevPort;
                    refreshPortOptionLabels();
                    ui.addNotification(null, E('p', ['❌ Lỗi lưu cổng AT: ' + err]), 'error');
                });
            }
        }, '💾 Lưu & Ghim Theo Card');

        var atPortSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; background: #fafafa;' }, [
            E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 8px; color: #1e293b;' }, '📍 Cổng AT Modem (Tự bám theo Card WWAN):'),
            E('div', { style: 'display: flex; align-items: center; gap: 10px; flex-wrap: wrap; margin-bottom: 6px;' }, [
                atPortSelect,
                savePortBtn
            ]),
            E('div', { style: 'font-size: 11.5px; line-height: 1.5; color: #64748b;' }, [
                E('b', {}, 'Gợi ý: '),
                E('span', {}, 'Tự động lọc qua lệnh ATI & lưu riêng theo card WWAN (Quectel: /dev/ttyUSB2 • FM350: /dev/ttyUSB3 | wwan0at0 • Sierra: /dev/ttyUSB0)')
            ])
        ]);

        // 5. Đổi IMEI & Khóa Băng Tần
        var imeiPlaceholder = (rfStatus && rfStatus.imei) ? ('IMEI hiện tại: ' + rfStatus.imei) : 'Nhập số IMEI mới (15 số)';
        var imeiInput = E('input', { type: 'text', class: 'cbi-input-text', placeholder: imeiPlaceholder, style: 'width: 260px; height: 38px; font-weight: 800; font-family: monospace; border-radius: 6px;' });
        var genImeiBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-weight: 700; font-size: 12px; padding: 6px 12px; border-radius: 6px; background: #ffffff; border: 1px solid #cbd5e1;',
            click: function() {
                var prefix = "86428404";
                var body = Math.floor(Math.random() * 900000 + 100000).toString();
                var imei14 = prefix + body;
                var sum = 0;
                for (var i = 0; i < 14; i++) {
                    var n = parseInt(imei14[i]);
                    if (i % 2 !== 0) { n *= 2; if (n > 9) n = (n % 10) + 1; }
                    sum += n;
                }
                var checkDigit = (10 - (sum % 10)) % 10;
                imeiInput.value = imei14 + checkDigit;
            }
        }, '🎲 Tạo IMEI');

        var refreshRfStatus = function(btn, idleLabel, onReady, missingMsg) {
            var liveCard = (rfStatus && rfStatus.card_id) ? rfStatus.card_id : '';
            if (liveCard) { onReady(liveCard); return; }
            btn.disabled = true;
            btn.textContent = '⏳ Đang nhận diện...';
            callGetRfStatus().then(function(fresh) {
                btn.disabled = false;
                btn.textContent = idleLabel;
                if (fresh && typeof fresh === 'object') {
                    rfStatus = fresh;
                    ctx.rfStatus = fresh;
                    if (fresh.imei && !imeiInput.value) imeiInput.placeholder = 'IMEI hiện tại: ' + fresh.imei;
                }
                var cardNow = (rfStatus && rfStatus.card_id) ? rfStatus.card_id : '';
                if (!cardNow) { alert(missingMsg); return; }
                onReady(cardNow);
            }).catch(function() {
                btn.disabled = false;
                btn.textContent = idleLabel;
                alert(missingMsg);
            });
        };

        var applyImeiBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-weight: 750; font-size: 12.5px; padding: 6px 16px; border-radius: 6px;',
            click: function() {
                var im = imeiInput.value.trim();
                if (!im.match(/^[0-9]{15}$/)) { alert('IMEI phải đủ 15 chữ số!'); return; }
                refreshRfStatus(applyImeiBtn, '📲 Đổi IMEI', function(liveCard) {
                    if (!confirm("Xác nhận đổi IMEI cho card [" + liveCard + "] sang: " + im + "? Modem sẽ khởi động lại sóng.")) return;
                    callChangeIMEI(im, 'auto', liveCard, selectedIface || '', savedActivePort || '').then(function(r) {
                        ui.addNotification(null, E('p', [(r && r.message) || '✅ Đã đổi IMEI thành công!']), r && r.success === false ? 'error' : 'info');
                    }).catch(function(err) {
                        ui.addNotification(null, E('p', ['❌ Lỗi đổi IMEI: ' + err]), 'error');
                    });
                }, 'Chưa xác định được danh tính phần cứng (card_id) của Modem hiện tại. Vui lòng kiểm tra cổng AT Modem và tải lại trang trước khi đổi IMEI!');
            }
        }, '📲 Đổi IMEI');

        var restoreImeiBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-weight: 700; font-size: 12px; padding: 6px 12px; border-radius: 6px; background: #fff7ed; color: #9a3412; border: 1px solid #fed7aa; cursor: pointer;',
            click: function() {
                var runRestore = function(expCard, cCard, cImei) {
                    callRestoreIMEI(expCard || '', cCard || '', cImei || '', selectedIface || '').then(function(r) {
                        if (r && r.success === false && r.code === 'legacy_backup_unverified' && r.card_id && r.legacy_original_imei && !cCard) {
                            var legPrompt = 'Phát hiện bản sao lưu original_imei.dat dạng cũ (' + r.legacy_original_imei + ') chưa gắn danh tính card.\n\n' +
                                'Xác nhận bản sao lưu này thuộc ĐÚNG card modem hiện tại:\n' + r.card_id + '\nvà tiến hành khôi phục?';
                            if (confirm(legPrompt)) {
                                runRestore(r.card_id, r.card_id, r.legacy_original_imei);
                            }
                            return;
                        }
                        ui.addNotification(null, E('p', [(r && r.message) ? r.message : 'Đã thực hiện khôi phục IMEI gốc!']), (r && r.success) ? 'info' : 'warning');
                    }).catch(function(err) {
                        ui.addNotification(null, E('p', ['❌ Lỗi khôi phục IMEI: ' + err]), 'error');
                    });
                };

                refreshRfStatus(restoreImeiBtn, '🔄 Khôi Phục IMEI Gốc', function(liveCard) {
                    var orig = (rfStatus && rfStatus.original_imei) ? rfStatus.original_imei : '';
                    var legacyUnbound = Boolean(rfStatus && rfStatus.legacy_unbound && rfStatus.legacy_original_imei);
                    var legacyIm = (rfStatus && rfStatus.legacy_original_imei) ? rfStatus.legacy_original_imei : '';

                    if (legacyUnbound && liveCard && legacyIm) {
                        var legMsg = 'Phát hiện bản sao lưu IMEI cũ (' + legacyIm + ') chưa gắn danh tính card.\n\n' +
                            'Xác nhận IMEI gốc này thuộc ĐÚNG card hiện tại (' + liveCard + ') để khôi phục và chuyển sang định dạng gắn thẻ?';
                        if (!confirm(legMsg)) return;
                        runRestore(liveCard, liveCard, legacyIm);
                        return;
                    }

                    var msg = orig ? ('Khôi phục lại IMEI gốc (' + orig + ') cho card ' + liveCard + '?') : ('Khôi phục lại IMEI gốc đã sao lưu cho card ' + liveCard + '?');
                    if (!confirm(msg)) return;
                    runRestore(liveCard, '', '');
                }, 'Chưa xác định được danh tính card modem hiện tại (card_id). Vui lòng kiểm tra cổng AT Modem và tải lại trang trước khi khôi phục IMEI gốc!');
            }
        }, '🔄 Khôi Phục IMEI Gốc');

        var bandPresetSelect = E('select', { class: 'cbi-input-select', style: 'width: 100%; height: 38px; font-weight: 700; border-radius: 6px; margin-bottom: 10px;' }, [
            E('option', { value: 'auto_carrier' }, '⚡ Tự Động Khóa 5G Theo SIM Đang Dùng (Khuyên dùng)'),
            E('option', { value: 'viettel_5g' }, '🔴 Viettel 5G Max (Khóa n41 Vàng + n78/n28 + LTE B1/B3/B7/B8/B28/B40/B41)'),
            E('option', { value: 'vina_5g' }, '🔵 VinaPhone 5G Max (Khóa n77/n78 + LTE B1/B3/B8)'),
            E('option', { value: 'mobi_5g' }, '🟡 MobiFone 5G Max (Khóa n77/n78 + LTE B1/B3/B7/B8)'),
            E('option', { value: 'wintel_5g' }, '🔴 Wintel 5G Max (Chạy hạ tầng VNPT n77/n78)'),
            E('option', { value: 'vietnamobile' }, '🟠 Vietnamobile 4G (Khóa LTE B3/B8)'),
            E('option', { value: 'reset_all' }, '🔄 Tự Động Mở Rộng (Khôi phục toàn bộ băng tần)')
        ]);

        var applyBandBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-weight: 750; font-size: 12.5px; padding: 6px 16px; border-radius: 6px;',
            click: function() {
                var bm = bandPresetSelect.value;
                applyBandBtn.textContent = '⏳ Đang áp dụng...';
                callSetBandLock(bm, selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(r) {
                    applyBandBtn.textContent = '🔒 Khóa Băng Tần Nhanh';
                    ui.addNotification(null, E('p', [(r && r.message) || '✅ Đã áp dụng cấu hình băng tần!']), (r && r.success === false) ? 'error' : 'info');
                }).catch(function(err) {
                    applyBandBtn.textContent = '🔒 Khóa Băng Tần Nhanh';
                    ui.addNotification(null, E('p', ['❌ Lỗi khóa băng tần: ' + err]), 'error');
                });
            }
        }, '🔒 Khóa Băng Tần Nhanh');

        // 5.1. Manual Band Picker & RAT Selector (Option 1 - v2.2.0)
        var lteBandDefs = [
            { id: '1', label: 'B1 (2100)' },
            { id: '3', label: 'B3 (1800)' },
            { id: '7', label: 'B7 (2600)' },
            { id: '8', label: 'B8 (900)' },
            { id: '28', label: 'B28 (700)' },
            { id: '40', label: 'B40 (2300)' },
            { id: '41', label: 'B41 (2600)' }
        ];
        var nrBandDefs = [
            { id: '28', label: 'n28 (700)' },
            { id: '41', label: 'n41 (2600)' },
            { id: '77', label: 'n77 (3700)' },
            { id: '78', label: 'n78 (3500)' }
        ];
        var lteBandChecks = {};
        var nrBandChecks = {};
        var nsaNrBandChecks = {};

        var ratModeSelect = E('select', { class: 'cbi-input-select', style: 'min-width: 260px; height: 36px; font-weight: 700; border-radius: 6px;' }, [
            E('option', { value: 'lte_nr' }, '⚡ 5G + 4G (NSA/SA - Khuyên dùng)'),
            E('option', { value: 'auto' }, '🔄 Tự Động (Auto 5G/4G/3G)'),
            E('option', { value: 'nr_only' }, '🚀 Chỉ 5G SA (NR5G Only)'),
            E('option', { value: 'lte_only' }, '📶 Chỉ 4G LTE (Né 5G yếu)')
        ]);

        function makeBandPill(bandObj, mapObj, accentBg, accentBorder, accentColor) {
            var cb = E('input', { type: 'checkbox', style: 'margin: 0; width: 15px; height: 15px; cursor: pointer;' });
            mapObj[bandObj.id] = cb;
            return E('label', {
                style: 'display: inline-flex; align-items: center; gap: 6px; padding: 5px 11px; border-radius: 6px; font-size: 12.5px; font-weight: 700; cursor: pointer; background: ' + accentBg + '; border: 1.5px solid ' + accentBorder + '; color: ' + accentColor + '; user-select: none;'
            }, [ cb, bandObj.label ]);
        }

        var lteBandWrap = E('div', { style: 'display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 10px;' },
            lteBandDefs.map(function(b) { return makeBandPill(b, lteBandChecks, '#eff6ff', '#bfdbfe', '#1e40af'); })
        );
        var nrBandLabel = E('div', { style: 'font-size: 12px; font-weight: 750; color: #166534; margin-bottom: 5px;' }, '5G NR Bands (SA / Chung):');
        var nrBandWrap = E('div', { style: 'display: flex; flex-wrap: wrap; gap: 8px; margin-bottom: 8px;' },
            nrBandDefs.map(function(b) { return makeBandPill(b, nrBandChecks, '#f0fdf4', '#86efac', '#166534'); })
        );
        var splitSaNsaChk = E('input', { type: 'checkbox', style: 'margin: 0; width: 15px; height: 15px; cursor: pointer;' });
        var splitSaNsaRow = E('label', {
            style: 'display: inline-flex; align-items: center; gap: 6px; font-size: 12px; font-weight: 700; color: #0f766e; margin-bottom: 8px; cursor: pointer;'
        }, [ splitSaNsaChk, 'Tách riêng băng tần 5G SA & 5G NSA' ]);
        var nsaNrBandLabel = E('div', { style: 'display: none; font-size: 12px; font-weight: 750; color: #0f766e; margin-bottom: 5px;' }, '5G NSA NR Bands (chỉ EN-DC):');
        var nsaNrBandWrap = E('div', { style: 'display: none; flex-wrap: wrap; gap: 8px; margin-bottom: 12px;' },
            nrBandDefs.map(function(b) { return makeBandPill(b, nsaNrBandChecks, '#f0fdfa', '#99f6e4', '#0f766e'); })
        );
        splitSaNsaChk.addEventListener('change', function() {
            var show = Boolean(splitSaNsaChk.checked);
            nsaNrBandLabel.style.display = show ? 'block' : 'none';
            nsaNrBandWrap.style.display = show ? 'flex' : 'none';
        });
        function ensureBandPills(csvStr, prefix, mapObj, wrapEl, bg, bd, fg) {
            String(csvStr || '').split(',').filter(Boolean).forEach(function(id) {
                if (!/^[0-9]+$/.test(id) || mapObj[id]) return;
                wrapEl.appendChild(makeBandPill({ id: id, label: prefix + id }, mapObj, bg, bd, fg));
            });
        }
        function syncXmmBandUi(isXmm) {
            var xmm = Boolean(isXmm);
            for (var ri = 0; ri < ratModeSelect.options.length; ri++) {
                var ropt = ratModeSelect.options[ri];
                if (ropt.value === 'nr_only') {
                    ropt.disabled = xmm;
                    ropt.hidden = xmm;
                    ropt.style.display = xmm ? 'none' : '';
                }
            }
            if (xmm && ratModeSelect.value === 'nr_only') {
                ratModeSelect.value = 'lte_only';
            }
            nrBandLabel.style.display = xmm ? 'none' : '';
            nrBandWrap.style.display = xmm ? 'none' : 'flex';
            Object.keys(nrBandChecks).forEach(function(k) {
                nrBandChecks[k].disabled = xmm;
                if (xmm) nrBandChecks[k].checked = false;
            });
        }
        syncXmmBandUi(/L850|L860|XMM7360|XMM7560/i.test(String((rfStatus && rfStatus.model) || '')));
        var bandStateInfo = E('div', { style: 'font-size: 12px; color: #475569; margin-bottom: 10px; font-weight: 600;' },
            '💡 Nhấn "Đọc Band Hiện Tại" để đồng bộ băng tần đang mở từ card WWAN, rồi tick chọn các band muốn ép.'
        );

        var readBandBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-weight: 700; font-size: 12px; padding: 6px 12px; border-radius: 6px; background: #ffffff; border: 1px solid #cbd5e1; cursor: pointer;',
            click: function() {
                readBandBtn.textContent = '⏳ Đang đọc...';
                var mySeq = cardSwitchSeq;
                callGetBandState(selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(st) {
                    if (mySeq !== cardSwitchSeq) return;
                    readBandBtn.textContent = '🔍 Đọc Band Hiện Tại';
                    if (!st || st.success === false) {
                        bandStateInfo.textContent = '⚠️ ' + ((st && st.message) || 'Không đọc được trạng thái band từ modem.');
                        return;
                    }
                    var isXmm = (st.vendor === 'fibocom_xmm');
                    syncXmmBandUi(isXmm);
                    ensureBandPills(st.supported_lte_bands, 'B', lteBandChecks, lteBandWrap, '#eff6ff', '#bfdbfe', '#1e40af');
                    if (!isXmm) {
                        ensureBandPills(st.supported_nr_sa_bands, 'n', nrBandChecks, nrBandWrap, '#f0fdf4', '#86efac', '#166534');
                        ensureBandPills(st.supported_nr_nsa_bands, 'n', nsaNrBandChecks, nsaNrBandWrap, '#f0fdfa', '#99f6e4', '#0f766e');
                    }
                    if (st.rat && !(isXmm && st.rat === 'nr_only')) ratModeSelect.value = st.rat;
                    var lteSet = (st.lte_bands || '').split(',').filter(Boolean);
                    var nrSet = isXmm ? [] : (st.nr_bands || '').split(',').filter(Boolean);
                    var nsaSet = isXmm ? [] : (st.nsa_nr_bands || '').split(',').filter(Boolean);
                    Object.keys(lteBandChecks).forEach(function(k) { lteBandChecks[k].checked = (lteSet.indexOf(k) !== -1); });
                    Object.keys(nrBandChecks).forEach(function(k) { nrBandChecks[k].checked = (nrSet.indexOf(k) !== -1); });
                    Object.keys(nsaNrBandChecks).forEach(function(k) { nsaNrBandChecks[k].checked = (nsaSet.indexOf(k) !== -1); });
                    if (st.supports_sa_nsa_split && nsaSet.length > 0 && nsaSet.join(',') !== nrSet.join(',')) {
                        splitSaNsaChk.checked = true;
                        nsaNrBandLabel.style.display = 'block';
                        nsaNrBandWrap.style.display = 'flex';
                    }
                    bandStateInfo.textContent = '📡 Modem [' + (st.vendor || 'auto').toUpperCase() + '] • Chế độ: ' + (st.rat || 'auto') +
                        ' • LTE: [' + (st.lte_bands || 'Auto') + ']' +
                        (isXmm ? ' • (4G LTE-A XMM)' : (' • 5G SA: [' + (st.nr_bands || 'Auto') + ']' + (st.nsa_nr_bands ? (' • NSA: [' + st.nsa_nr_bands + ']') : ''))) +
                        (st.supports_custom === false ? ' (Sierra chỉ hỗ trợ đổi RAT)' : '');
                }).catch(function(err) {
                    if (mySeq !== cardSwitchSeq) return;
                    readBandBtn.textContent = '🔍 Đọc Band Hiện Tại';
                    bandStateInfo.textContent = '❌ Lỗi đọc band: ' + err;
                });
            }
        }, '🔍 Đọc Band Hiện Tại');

        var applyCustomBandBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-weight: 750; font-size: 12.5px; padding: 6px 16px; border-radius: 6px;',
            click: function() {
                var rat = ratModeSelect.value;
                var lteSel = Object.keys(lteBandChecks).filter(function(k) { return lteBandChecks[k].checked; });
                var nrSel = Object.keys(nrBandChecks).filter(function(k) { return nrBandChecks[k].checked; });
                var nsaSel = splitSaNsaChk.checked ? Object.keys(nsaNrBandChecks).filter(function(k) { return nsaNrBandChecks[k].checked; }) : [];
                if (rat === 'lte_only' && lteSel.length === 0) {
                    alert('Chế độ Chỉ 4G LTE yêu cầu chọn ít nhất 1 băng tần LTE!');
                    return;
                }
                if (rat === 'nr_only' && nrSel.length === 0 && nsaSel.length === 0) {
                    alert('Chế độ Chỉ 5G SA yêu cầu chọn ít nhất 1 băng tần 5G NR!');
                    return;
                }
                if (rat === 'lte_nr' && lteSel.length === 0 && nrSel.length === 0 && nsaSel.length === 0) {
                    alert('Vui lòng chọn ít nhất 1 băng tần LTE hoặc 5G NR (hoặc nhấn Mở Khóa Toàn Bộ)!');
                    return;
                }
                applyCustomBandBtn.textContent = '⏳ Đang khóa...';
                callSetCustomBands(rat, lteSel.join(','), nrSel.join(','), nsaSel.join(','), selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(r) {
                    applyCustomBandBtn.textContent = '✅ Áp Dụng Band Tự Chọn';
                    var ok = Boolean(r && r.success !== false);
                    var msg = (r && r.message) || 'Đã cập nhật băng tần tùy chọn!';
                    ui.addNotification(null, E('p', [msg]), ok ? 'info' : 'error');
                    if (ok) bandStateInfo.textContent = '✅ ' + msg;
                }).catch(function(err) {
                    applyCustomBandBtn.textContent = '✅ Áp Dụng Band Tự Chọn';
                    ui.addNotification(null, E('p', ['❌ Lỗi áp dụng band: ' + err]), 'error');
                });
            }
        }, '✅ Áp Dụng Band Tự Chọn');

        var resetAllBandBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-weight: 700; font-size: 12px; padding: 6px 12px; border-radius: 6px; background: #fff7ed; color: #9a3412; border: 1px solid #fed7aa; cursor: pointer;',
            click: function() {
                resetAllBandBtn.textContent = '⏳ Đang mở...';
                callSetBandLock('reset_all', selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(r) {
                    resetAllBandBtn.textContent = '🔄 Mở Khóa Toàn Bộ';
                    ratModeSelect.value = 'auto';
                    Object.keys(lteBandChecks).forEach(function(k) { lteBandChecks[k].checked = false; });
                    Object.keys(nrBandChecks).forEach(function(k) { nrBandChecks[k].checked = false; });
                    Object.keys(nsaNrBandChecks).forEach(function(k) { nsaNrBandChecks[k].checked = false; });
                    ui.addNotification(null, E('p', [(r && r.message) || 'Đã khôi phục toàn bộ băng tần!']), (r && r.success === false) ? 'error' : 'info');
                }).catch(function(err) {
                    resetAllBandBtn.textContent = '🔄 Mở Khóa Toàn Bộ';
                    ui.addNotification(null, E('p', ['❌ Lỗi: ' + err]), 'error');
                });
            }
        }, '🔄 Mở Khóa Toàn Bộ');

        // 5.2. Live Serving Cell Telemetry Card + Pure-SVG RF Sparkline & Thermal Guard
        var cellGridBox = E('div', {});
        var neighbourBox = E('div', { style: 'margin-top: 8px;' });
        var cellActionBox = E('div', { style: 'display: flex; gap: 8px; align-items: center; flex-wrap: wrap; margin-top: 10px;' });
        var cellReqGen = 0;
        var aimActive = false, aimSessionId = 0, aimTimer = null, aimInFlight = false, aimCount = 0;
        var aimCellKey = '', aimRsrpHist = [], aimSinrHist = [];
        var aimPeakRsrp = null, aimPeakSinr = null, aimPeakTs = 0;
        var lastCellData = null;

        function calcMedian(arr) {
            if (!arr || !arr.length) return null;
            var sorted = arr.slice().sort(function(a, b) { return a - b; });
            return sorted[Math.floor(sorted.length / 2)];
        }

        function stopAiming() {
            aimActive = false;
            aimSessionId++;
            aimInFlight = false;
            if (aimTimer) { clearInterval(aimTimer); aimTimer = null; }
        }

        function onVisChange() {
            if (!cellGridBox.isConnected) {
                document.removeEventListener('visibilitychange', onVisChange);
                stopAiming();
                return;
            }
            if (document.hidden && aimActive) {
                stopAiming();
                if (lastCellData) renderCellGrid(lastCellData);
            }
        }
        document.addEventListener('visibilitychange', onVisChange);

        function updateAimingStats(ci) {
            if (!ci || ci.success === false) return;
            var cellKey = [ci.lte_cellid || '', ci.lte_band || '', ci.nr_band || '', ci.nr_arfcn || ''].join('|');
            if (cellKey !== aimCellKey) {
                aimCellKey = cellKey;
                aimRsrpHist = [];
                aimSinrHist = [];
                aimPeakRsrp = null;
                aimPeakSinr = null;
                aimPeakTs = 0;
            }
            var rVal = parseFloat((ci.nr_rsrp && ci.nr_rsrp !== '--') ? ci.nr_rsrp : ci.lte_rsrp);
            var sVal = parseFloat((ci.nr_sinr && ci.nr_sinr !== '--') ? ci.nr_sinr : ci.lte_sinr);
            var nowMs = Date.now();
            if (aimPeakTs && (nowMs - aimPeakTs) > 15000) {
                if (aimPeakRsrp !== null) aimPeakRsrp = Math.round((aimPeakRsrp - 1) * 10) / 10;
                if (aimPeakSinr !== null) aimPeakSinr = Math.round((aimPeakSinr - 0.5) * 10) / 10;
                aimPeakTs = nowMs;
            }
            if (isFinite(rVal)) {
                aimRsrpHist.push(rVal);
                if (aimRsrpHist.length > 3) aimRsrpHist.shift();
                if (aimPeakRsrp === null || rVal >= aimPeakRsrp) { aimPeakRsrp = rVal; aimPeakTs = nowMs; }
            }
            if (isFinite(sVal)) {
                aimSinrHist.push(sVal);
                if (aimSinrHist.length > 3) aimSinrHist.shift();
                if (aimPeakSinr === null || sVal >= aimPeakSinr) { aimPeakSinr = sVal; aimPeakTs = nowMs; }
            }
        }

        function fetchCellSafe() {
            var mySeq = cardSwitchSeq;
            var myGen = ++cellReqGen;
            return callGetCellInfo(selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(ci) {
                if (mySeq !== cardSwitchSeq || myGen !== cellReqGen) return ci;
                lastCellData = ci;
                if (aimActive) updateAimingStats(ci);
                renderCellGrid(ci);
                return ci;
            });
        }

        function buildRfSparklineSvg(history) {
            if (!Array.isArray(history) || history.length < 2) return null;
            var ns = 'http://www.w3.org/2000/svg';
            var w = 320, h = 54, pad = 4;
            var svg = document.createElementNS(ns, 'svg');
            svg.setAttribute('viewBox', '0 0 ' + w + ' ' + h);
            svg.setAttribute('width', '100%');
            svg.setAttribute('height', String(h));
            svg.style.display = 'block';
            function makeLine(vals, minV, maxV, stroke) {
                var segments = [];
                var cur = [];
                var n = vals.length;
                for (var i = 0; i < n; i++) {
                    var raw = vals[i];
                    if (raw === null || raw === undefined || raw === '') {
                        if (cur.length >= 2) segments.push(cur);
                        cur = [];
                        continue;
                    }
                    var v = Number(raw);
                    if (!isFinite(v)) {
                        if (cur.length >= 2) segments.push(cur);
                        cur = [];
                        continue;
                    }
                    var clamped = Math.max(minV, Math.min(maxV, v));
                    var x = pad + (i / Math.max(1, n - 1)) * (w - pad * 2);
                    var y = h - pad - ((clamped - minV) / (maxV - minV)) * (h - pad * 2);
                    cur.push(x.toFixed(1) + ',' + y.toFixed(1));
                }
                if (cur.length >= 2) segments.push(cur);
                segments.forEach(function(pts) {
                    var pl = document.createElementNS(ns, 'polyline');
                    pl.setAttribute('fill', 'none');
                    pl.setAttribute('stroke', stroke);
                    pl.setAttribute('stroke-width', '2');
                    pl.setAttribute('stroke-linecap', 'round');
                    pl.setAttribute('stroke-linejoin', 'round');
                    pl.setAttribute('points', pts.join(' '));
                    svg.appendChild(pl);
                });
            }
            makeLine(history.map(function(p) { return p.rsrp; }), -125, -65, '#2563eb');
            makeLine(history.map(function(p) { return p.sinr; }), -5, 35, '#16a34a');
            return svg;
        }

        var refreshCellBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-weight: 700; font-size: 12px; padding: 6px 12px; border-radius: 6px; background: #ffffff; border: 1px solid #cbd5e1; cursor: pointer;',
            click: function() {
                refreshCellBtn.textContent = '⏳ Đang quét...';
                fetchCellSafe().then(function() {
                    refreshCellBtn.textContent = '🔄 Làm Mới Cell';
                }).catch(function(err) {
                    refreshCellBtn.textContent = '🔄 Làm Mới Cell';
                    ui.addNotification(null, E('p', ['❌ Lỗi đọc thông số Cell: ' + err]), 'error');
                });
            }
        }, '🔄 Làm Mới Cell');

        var aimBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-weight: 700; font-size: 12px; padding: 6px 12px; border-radius: 6px; background: #ecfdf5; color: #065f46; border: 1px solid #6ee7b7; cursor: pointer;',
            click: function() {
                if (aimActive) {
                    stopAiming();
                    if (lastCellData) renderCellGrid(lastCellData);
                    return;
                }
                aimActive = true;
                aimCount = 0;
                aimRsrpHist = [];
                aimSinrHist = [];
                aimPeakRsrp = null;
                aimPeakSinr = null;
                aimPeakTs = Date.now();
                var mySid = ++aimSessionId;
                var runTick = function() {
                    if (!cellGridBox.isConnected) {
                        document.removeEventListener('visibilitychange', onVisChange);
                        stopAiming();
                        return;
                    }
                    if (!aimActive || mySid !== aimSessionId || document.hidden) {
                        stopAiming();
                        return;
                    }
                    if (aimInFlight) return;
                    if (aimCount >= 20) {
                        stopAiming();
                        if (lastCellData) renderCellGrid(lastCellData);
                        return;
                    }
                    aimInFlight = true;
                    aimCount++;
                    var tickSeq = cardSwitchSeq;
                    callGetCellInfo(selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(ci) {
                        aimInFlight = false;
                        if (!aimActive || mySid !== aimSessionId || tickSeq !== cardSwitchSeq) return;
                        lastCellData = ci;
                        updateAimingStats(ci);
                        if (aimCount >= 20) stopAiming();
                        renderCellGrid(ci);
                    }).catch(function() {
                        aimInFlight = false;
                    });
                };
                runTick();
                aimTimer = setInterval(runTick, 3000);
            }
        }, '📡 Canh Sóng 5G (60s)');

        var scanNbrBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-weight: 700; font-size: 12px; padding: 6px 12px; border-radius: 6px; background: #eff6ff; color: #1e40af; border: 1px solid #93c5fd; cursor: pointer;',
            click: function() {
                if (aimActive) {
                    stopAiming();
                    if (lastCellData) renderCellGrid(lastCellData);
                }
                scanNbrBtn.disabled = true;
                scanNbrBtn.textContent = '⏳ Đang quét trạm...';
                var mySeq = cardSwitchSeq;
                var snapIface = selectedIface || '';
                var snapCardId = selectedCardId || '';
                var snapPort = savedActivePort || '';
                var snapGen = selectedGenTag || '';
                callGetNeighbours(snapIface, snapCardId, snapPort, snapGen).then(function(r) {
                    if (mySeq !== cardSwitchSeq) return;
                    scanNbrBtn.disabled = false;
                    scanNbrBtn.textContent = '🔍 Quét Trạm Lân Cận';
                    neighbourBox.innerHTML = '';
                    if (!r || !r.success) {
                        neighbourBox.appendChild(E('div', { style: 'padding: 8px 10px; border-radius: 6px; background: #fff7ed; border: 1px solid #fdba74; font-size: 11.5px; color: #9a3412;' }, [(r && r.message) || 'Không quét được trạm lân cận!']));
                        return;
                    }
                    var list = Array.isArray(r.cells) ? r.cells : [];
                    if (!list.length) {
                        neighbourBox.appendChild(E('div', { style: 'padding: 8px 10px; border-radius: 6px; background: #f8fafc; border: 1px solid #e2e8f0; font-size: 11.5px; color: #475569;' }, ['Chưa ghi nhận trạm hàng xóm nào quanh vị trí này.']));
                        return;
                    }
                    var tbl = E('div', { style: 'padding: 8px 10px; border-radius: 8px; background: #f8fafc; border: 1px solid #cbd5e1; font-size: 11.5px; color: #0f172a;' }, [
                        E('div', { style: 'font-weight: 800; margin-bottom: 6px;' }, ['📡 Trạm lân cận (' + list.length + '):'])
                    ]);
                    list.slice(0, 8).forEach(function(c) {
                        var isNr = /nr|5g/i.test(String(c.rat || ''));
                        var row = E('div', { style: 'display: flex; justify-content: space-between; align-items: center; gap: 8px; flex-wrap: wrap; padding: 4px 0; border-top: 1px dashed #e2e8f0;' }, [
                            E('span', { style: 'font-family: monospace;' }, [(c.rat || 'LTE') + ' (' + (c.scope || '-') + ') • PCI ' + (c.pci || '--') + ' • Kênh ' + (c.earfcn || '--') + ' • RSRP ' + (c.rsrp || '--') + ' dBm | RSRQ ' + (c.rsrq || '--')])
                        ]);
                        if (c.lockable && /^[0-9]+$/.test(String(c.pci || '')) && /^[0-9]+$/.test(String(c.earfcn || ''))) {
                            row.appendChild(E('button', {
                                class: 'btn',
                                style: 'padding: 2px 8px; font-size: 11px; font-weight: 700; background: #eff6ff; color: #1d4ed8; border: 1px solid #93c5fd; border-radius: 5px; cursor: pointer;',
                                click: function() {
                                    if (mySeq !== cardSwitchSeq) {
                                        ui.addNotification(null, E('p', ['⚠️ Card modem đã chuyển — vui lòng quét lại trạm lân cận cho card hiện tại!']), 'warning');
                                        return;
                                    }
                                    clRatSel.value = isNr ? 'nr' : 'lte';
                                    clPciInput.value = String(c.pci);
                                    clArfcnInput.value = String(c.earfcn);
                                    syncManualClFields();
                                    if (isNr) {
                                        try {
                                            if (clScsSel && clScsSel.scrollIntoView) clScsSel.scrollIntoView({ behavior: 'smooth', block: 'center' });
                                            if (clScsSel && clScsSel.focus) clScsSel.focus();
                                        } catch (e) {}
                                        ui.addNotification(null, E('p', ['ℹ️ Đã điền PCI/NR-ARFCN — vui lòng chọn thêm SCS (kHz) và NR Band trước khi khóa 5G NR!']), 'info');
                                        return;
                                    }
                                    if (!confirm('Khóa cứng vào trạm LTE PCI ' + c.pci + ' / EARFCN ' + c.earfcn + '?')) return;
                                    callSetCellLock('lock', 'lte', String(c.pci), String(c.earfcn), '', '', snapIface, snapCardId, snapPort, snapGen).then(function(res) {
                                        ui.addNotification(null, E('p', [(res && res.message) || 'Đã khóa trạm lân cận!']), (res && res.success === false) ? 'error' : 'info');
                                        fetchCellSafe().catch(function() {});
                                    }).catch(function(err) {
                                        ui.addNotification(null, E('p', ['❌ Lỗi khóa trạm: ' + err]), 'error');
                                    });
                                }
                            }, [isNr ? '📌 Điền khóa 5G NR' : '📌 Khóa trạm này']));
                        }
                        tbl.appendChild(row);
                    });
                    neighbourBox.appendChild(tbl);
                }).catch(function(err) {
                    if (mySeq !== cardSwitchSeq) return;
                    scanNbrBtn.disabled = false;
                    scanNbrBtn.textContent = '🔍 Quét Trạm Lân Cận';
                    ui.addNotification(null, E('p', ['❌ Lỗi quét trạm lân cận: ' + err]), 'error');
                });
            }
        }, '🔍 Quét Trạm Lân Cận');

        var rotateIpBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-weight: 700; font-size: 12px; padding: 6px 12px; border-radius: 6px; background: #eff6ff; color: #1d4ed8; border: 1px solid #bfdbfe;',
            click: function() {
                if (!confirm('Tạm ngắt phiên dữ liệu 2–5 giây để xin cấp IP mới (tự xả conntrack cũ)?')) return;
                rotateIpBtn.disabled = true;
                rotateIpBtn.textContent = '⏳ Đang đổi IP...';
                callRotateModemIP(curIfaceName || smsRes.act_iface || '').then(function(r) {
                    rotateIpBtn.disabled = false;
                    rotateIpBtn.textContent = '🔄 Đổi IP Mới';
                    var cgnatTag = (r && r.is_cgnat) ? ' • ⚠️ CGNAT (100.64.x.x)' : ((r && r.new_ip) ? ' • 🌐 Public/Routable IP' : '');
                    ui.addNotification(null, E('p', [((r && r.message) || 'Đã làm mới IP!') + cgnatTag]), (r && r.success === false) ? 'error' : 'info');
                }).catch(function(err) {
                    rotateIpBtn.disabled = false;
                    rotateIpBtn.textContent = '🔄 Đổi IP Mới';
                    ui.addNotification(null, E('p', ['❌ Lỗi đổi IP: ' + err]), 'error');
                });
            }
        }, '🔄 Đổi IP Mới');

        function renderCellActions(ci) {
            cellActionBox.innerHTML = '';
            aimBtn.textContent = aimActive ? ('⏹ Dừng Canh Sóng (' + aimCount + '/20)') : '📡 Canh Sóng 5G (60s)';
            aimBtn.style.background = aimActive ? '#fef2f2' : '#ecfdf5';
            aimBtn.style.color = aimActive ? '#b91c1c' : '#065f46';
            aimBtn.style.borderColor = aimActive ? '#fca5a5' : '#6ee7b7';
            cellActionBox.appendChild(refreshCellBtn);
            cellActionBox.appendChild(rotateIpBtn);
            cellActionBox.appendChild(aimBtn);
            cellActionBox.appendChild(scanNbrBtn);
            if (ci && ci.supports_cell_lock === true) {
                cellActionBox.appendChild(E('button', {
                    class: 'btn cbi-button cbi-button-action',
                    style: 'font-weight: 700; font-size: 12px; padding: 6px 12px; border-radius: 6px;',
                    click: function() {
                        if (!confirm('Khóa cứng vào trạm BTS đang bắt? Lưu ý: nếu trạm bảo trì có thể mất sóng tới khi bấm Mở Khóa.')) return;
                        callSetCellLock('lock', '', '', '', '', '', selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(r) {
                            ui.addNotification(null, E('p', [(r && r.message) || 'Đã khóa trạm BTS!']), (r && r.success === false) ? 'error' : 'info');
                            fetchCellSafe().catch(function() {});
                        }).catch(function(err) {
                            ui.addNotification(null, E('p', ['❌ Lỗi khóa trạm BTS: ' + err]), 'error');
                        });
                    }
                }, '📌 Khóa Trạm Hiện Tại'));
                cellActionBox.appendChild(E('button', {
                    class: 'btn cbi-button',
                    style: 'font-weight: 700; font-size: 12px; padding: 6px 12px; border-radius: 6px; background: #fff7ed; color: #9a3412; border: 1px solid #fed7aa;',
                    click: function() {
                        callSetCellLock('unlock', '', '', '', '', '', selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(r) {
                            ui.addNotification(null, E('p', [(r && r.message) || 'Đã mở khóa trạm BTS!']), (r && r.success === false) ? 'error' : 'info');
                            fetchCellSafe().catch(function() {});
                        }).catch(function(err) {
                            ui.addNotification(null, E('p', ['❌ Lỗi mở khóa trạm BTS: ' + err]), 'error');
                        });
                    }
                }, '🔓 Mở Khóa Trạm'));
            } else {
                cellActionBox.appendChild(E('span', { style: 'font-size: 12px; color: #64748b;' }, '• Card Sierra/XMM dùng Chọn Băng Tần Thủ Công phía trên để tối ưu trạm an toàn, không gây kẹt cell.'));
            }
        }

        var rfAnchorA = null, rfAnchorB = null;
        function renderCellGrid(ci) {
            ci = ci || {};
            cellGridBox.innerHTML = '';
            var badgeRow = E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap; align-items: center; margin-bottom: 10px;' });
            if (ci.cell_lock_quarantined) {
                badgeRow.appendChild(E('span', {
                    style: 'display: inline-block; padding: 3px 9px; border-radius: 6px; font-size: 11.5px; font-weight: 750; background: #fef2f2; color: #991b1b; border: 1px solid #fecaca;'
                }, ['⚠️ Khóa Cell cũ đã được cách ly bởi Watchdog (quarantined) — hãy chọn trạm khác hoặc Mở Khóa!']));
            }
            if (ci.is_cell_locked) {
                badgeRow.appendChild(E('span', {
                    style: 'display: inline-block; padding: 3px 9px; border-radius: 6px; font-size: 11.5px; font-weight: 750; background: #fef3c7; color: #92400e; border: 1px solid #fde68a;'
                }, ['📌 Đang khóa Cell: ' + (ci.locked_details || 'Active')]));
            }
            if (ci.modem_temp && String(ci.modem_temp).trim() !== '') {
                var tNum = Number(ci.modem_temp);
                var th = (tNum >= 78 || ci.thermal_state === 'hot') ? 'hot' : (ci.thermal_state || 'normal');
                var tBg = (th === 'hot') ? '#fee2e2' : ((th === 'warm') ? '#fef3c7' : '#dcfce7');
                var tFg = (th === 'hot') ? '#991b1b' : ((th === 'warm') ? '#92400e' : '#166534');
                var tLbl = (tNum >= 78) ? '🔥 QUÁ NHIỆT (>78°C) — Kiểm tra tản nhiệt ngay' : ((th === 'hot') ? '🔥 Nóng — cần kiểm tra tản nhiệt' : ((th === 'warm') ? '🟡 Ấm' : '🟢 Bình thường'));
                badgeRow.appendChild(E('span', {
                    style: 'display: inline-block; padding: 3px 9px; border-radius: 6px; font-size: 11.5px; font-weight: 750; background: ' + tBg + '; color: ' + tFg + ';'
                }, ['🌡️ Nhiệt độ Modem: ' + ci.modem_temp + '°C • ' + tLbl]));
            }
            if (badgeRow.childNodes.length > 0) cellGridBox.appendChild(badgeRow);

            cellGridBox.appendChild(E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(240px, 1fr)); gap: 10px;' }, [
                E('div', { style: 'background: #ffffff; border: 1px solid #dbeafe; border-radius: 8px; padding: 10px 12px;' }, [
                    E('div', { style: 'font-weight: 800; font-size: 12.5px; color: #1d4ed8; margin-bottom: 4px;' }, ['📶 4G LTE Serving Cell (' + (ci.carrier_name || 'N/A') + ')']),
                    E('div', { style: 'font-size: 12px; color: #334155; font-family: monospace; line-height: 1.6; white-space: pre-line;' }, [
                        'Band: B' + (ci.lte_band || '--') + ' | PCI: ' + (ci.lte_pci || '--') + '\n' +
                        'EARFCN: ' + (ci.lte_earfcn || '--') + ' | Cell ID: ' + (ci.lte_cellid || '--') + '\n' +
                        'RSRP: ' + (ci.lte_rsrp || '--') + ' dBm | SINR: ' + (ci.lte_sinr || '--') + ' dB'
                    ])
                ]),
                E('div', { style: 'background: #ffffff; border: 1px solid #bbf7d0; border-radius: 8px; padding: 10px 12px;' }, [
                    E('div', { style: 'font-weight: 800; font-size: 12.5px; color: #15803d; margin-bottom: 4px;' }, '🚀 5G NR Serving Cell'),
                    E('div', { style: 'font-size: 12px; color: #334155; font-family: monospace; line-height: 1.6; white-space: pre-line;' }, [
                        'Band: n' + (ci.nr_band || '--') + ' | PCI: ' + (ci.nr_pci || '--') + '\n' +
                        'NR-ARFCN: ' + (ci.nr_arfcn || '--') + '\n' +
                        'SS-RSRP: ' + (ci.nr_rsrp || '--') + ' dBm | SS-SINR: ' + (ci.nr_sinr || '--') + ' dB'
                    ])
                ])
            ]));
            var caList = Array.isArray(ci.ca_carriers) ? ci.ca_carriers.filter(function(x) { return x && x.band; }) : [];
            if (caList.length > 0) {
                var caChips = E('div', { style: 'display: flex; flex-wrap: wrap; gap: 8px; margin-top: 6px;' });
                caList.forEach(function(cc) {
                    var isNrCc = /5g|nr/i.test(String(cc.rat || '')) || /^n/i.test(String(cc.band || ''));
                    var isPcc = /^pcc$/i.test(String(cc.role || ''));
                    var chipBg = isNrCc ? '#f0fdf4' : (isPcc ? '#eff6ff' : '#f8fafc');
                    var chipBd = isNrCc ? '#86efac' : (isPcc ? '#93c5fd' : '#cbd5e1');
                    var badgeBg = isNrCc ? '#15803d' : (isPcc ? '#1d4ed8' : '#475569');
                    var metaParts = [];
                    if (cc.pci) metaParts.push('PCI ' + cc.pci);
                    if (cc.arfcn) metaParts.push('CH ' + cc.arfcn);
                    if (cc.rsrp) metaParts.push('RSRP ' + cc.rsrp + ' dBm');
                    if (cc.sinr) metaParts.push('SINR ' + cc.sinr + ' dB');
                    caChips.appendChild(E('div', {
                        style: 'padding: 6px 10px; border-radius: 7px; background: ' + chipBg + '; border: 1px solid ' + chipBd + '; font-size: 11.5px; color: #0f172a; min-width: 155px;'
                    }, [
                        E('div', { style: 'display: flex; align-items: center; gap: 6px; font-weight: 800;' }, [
                            E('span', { style: 'display: inline-block; padding: 1px 6px; border-radius: 4px; font-size: 10px; color: #ffffff; background: ' + badgeBg + ';' }, [String(cc.role || 'CC')]),
                            E('span', {}, [String(cc.band) + (cc.bw_mhz ? (' • ' + cc.bw_mhz + ' MHz') : '')])
                        ]),
                        metaParts.length > 0
                            ? E('div', { style: 'margin-top: 3px; font-family: monospace; font-size: 10.5px; color: #475569;' }, [metaParts.join(' | ')])
                            : E('div', { style: 'margin-top: 3px; font-size: 10.5px; color: #64748b;' }, [String(cc.rat || (isNrCc ? '5G NR' : '4G LTE'))])
                    ]));
                });
                var caHdrChildren = [
                    E('span', { style: 'font-weight: 800; font-size: 12px; color: #0f172a;' }, ['⚡ Gộp Sóng Mang (Carrier Aggregation • ' + caList.length + ' sóng)'])
                ];
                if (ci.ca_total_bw_mhz && String(ci.ca_total_bw_mhz).trim() !== '') {
                    var bwPartial = (ci.ca_bw_complete === 0 || ci.ca_bw_complete === '0');
                    var bwLabel = bwPartial
                        ? ('Tổng tạm tính: ' + ci.ca_total_bw_mhz + ' MHz (' + (ci.ca_bw_known || 0) + '/' + (ci.ca_bw_total || caList.length) + ' sóng)')
                        : ('Tổng băng thông: ' + ci.ca_total_bw_mhz + ' MHz');
                    caHdrChildren.push(E('span', {
                        style: bwPartial
                            ? 'display: inline-block; padding: 2px 8px; border-radius: 999px; font-size: 11px; font-weight: 800; background: #fef3c7; color: #92400e; border: 1px solid #fcd34d;'
                            : 'display: inline-block; padding: 2px 8px; border-radius: 999px; font-size: 11px; font-weight: 800; background: #dcfce7; color: #166534; border: 1px solid #86efac;'
                    }, [bwLabel]));
                }
                cellGridBox.appendChild(E('div', {
                    style: 'margin-top: 10px; background: #ffffff; border: 1px solid #c7d2fe; border-radius: 8px; padding: 9px 12px;'
                }, [
                    E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 6px;' }, caHdrChildren),
                    caChips
                ]));
            }
            var sparkSvg = buildRfSparklineSvg(ci.rf_history);
            if (sparkSvg) {
                cellGridBox.appendChild(E('div', { style: 'margin-top: 10px; background: #ffffff; border: 1px solid #e2e8f0; border-radius: 8px; padding: 8px 12px;' }, [
                    E('div', { style: 'display: flex; justify-content: space-between; align-items: center; font-size: 11.5px; font-weight: 700; color: #475569; margin-bottom: 4px;' }, [
                        E('span', {}, ['📈 Biểu Đồ Sóng RAM-Only (' + ci.rf_history.length + ' mẫu gần nhất, 0 ghi Flash)']),
                        E('span', {}, [
                            E('span', { style: 'color: #2563eb; margin-right: 10px;' }, '━ RSRP (dBm)'),
                            E('span', { style: 'color: #16a34a;' }, '━ SINR (dB)')
                        ])
                    ]),
                    sparkSvg
                ]));
            }
            var hasNr = ci.nr_band && ci.nr_band !== '--';
            var hasLte = ci.lte_band && ci.lte_band !== '--';
            var rsrpRaw = (ci.nr_rsrp && ci.nr_rsrp !== '--') ? ci.nr_rsrp : ((ci.lte_rsrp && ci.lte_rsrp !== '--') ? ci.lte_rsrp : ci.rsrp);
            var sinrRaw = (ci.nr_sinr && ci.nr_sinr !== '--') ? ci.nr_sinr : ((ci.lte_sinr && ci.lte_sinr !== '--') ? ci.lte_sinr : ci.sinr);
            var curSnap = {
                band: hasNr ? ('n' + ci.nr_band) : (hasLte ? ('B' + ci.lte_band) : '--'),
                rsrp: parseFloat(rsrpRaw),
                sinr: parseFloat(sinrRaw)
            };
            var abCmpTxt = 'Bấm lưu Mốc A rồi dời router/ăng-ten và bấm lưu Mốc B để so sánh SINR/RSRP.';
            if (rfAnchorA && rfAnchorB) {
                var dR = (!isNaN(rfAnchorB.rsrp) && !isNaN(rfAnchorA.rsrp)) ? (rfAnchorB.rsrp - rfAnchorA.rsrp).toFixed(1) : '?';
                var dS = (!isNaN(rfAnchorB.sinr) && !isNaN(rfAnchorA.sinr)) ? (rfAnchorB.sinr - rfAnchorA.sinr).toFixed(1) : '?';
                abCmpTxt = 'Mốc A (' + rfAnchorA.band + ': RSRP ' + rfAnchorA.rsrp + ', SINR ' + rfAnchorA.sinr + ') → Mốc B (' + rfAnchorB.band + ': RSRP ' + rfAnchorB.rsrp + ', SINR ' + rfAnchorB.sinr + ') | Chênh lệch: RSRP ' + (parseFloat(dR) > 0 ? '+' : '') + dR + ' dBm, SINR ' + (parseFloat(dS) > 0 ? '+' : '') + dS + ' dB';
            } else if (rfAnchorA) {
                abCmpTxt = 'Đã lưu Mốc A (' + rfAnchorA.band + ': RSRP ' + rfAnchorA.rsrp + ' dBm, SINR ' + rfAnchorA.sinr + ' dB) — Hãy xoay ăng-ten và bấm "Lưu Mốc B"!';
            }
            if (aimActive || aimRsrpHist.length > 0) {
                var medR = calcMedian(aimRsrpHist);
                var medS = calcMedian(aimSinrHist);
                cellGridBox.appendChild(E('div', { style: 'margin-top: 8px; padding: 8px 12px; border-radius: 8px; background: #ecfdf5; border: 1px solid #6ee7b7; font-size: 11.5px; color: #065f46; font-weight: 700;' }, [
                    (aimActive ? ('📡 Canh Sóng (' + aimCount + '/20 • 3s/lượt): ') : '📡 Kết quả Canh Sóng: ') +
                    'Trung vị 3 mẫu: RSRP ' + (medR !== null ? medR : '--') + ' dBm | SINR ' + (medS !== null ? medS : '--') + ' dB' +
                    '  •  Đỉnh (15s): RSRP ' + (aimPeakRsrp !== null ? aimPeakRsrp : '--') + ' dBm | SINR ' + (aimPeakSinr !== null ? aimPeakSinr : '--') + ' dB'
                ]));
            }
            cellGridBox.appendChild(E('div', { style: 'margin-top: 8px; display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 8px; padding: 8px 12px; background: #f8fafc; border: 1px dashed #cbd5e1; border-radius: 8px; font-size: 11.5px;' }, [
                E('span', { style: 'color: #334155; font-weight: 700;' }, [ '📍 So sánh Ăng-ten A/B: ' + abCmpTxt ]),
                E('span', { style: 'display: inline-flex; gap: 6px;' }, [
                    E('button', { class: 'btn', style: 'padding: 3px 9px; font-size: 11px; font-weight: 700;', click: function() { rfAnchorA = curSnap; renderCellGrid(ci); } }, '📌 Lưu Mốc A'),
                    E('button', { class: 'btn', style: 'padding: 3px 9px; font-size: 11px; font-weight: 700;', click: function() { rfAnchorB = curSnap; renderCellGrid(ci); } }, '📌 Lưu Mốc B')
                ])
            ]));
            if (neighbourBox.childNodes.length > 0) cellGridBox.appendChild(neighbourBox);
            renderCellActions(ci);
        }
        renderCellGrid(cellRes);

        var clRatSel = E('select', { class: 'cbi-input-select', style: 'height: 32px; font-size: 12px; font-weight: 700; border-radius: 6px;' }, [
            E('option', { value: 'lte' }, '4G LTE'),
            E('option', { value: 'nr' }, '5G NR SA')
        ]);
        var clPciInput = E('input', { type: 'number', min: '0', max: '1007', placeholder: 'PCI (0..503/1007)', class: 'cbi-input-text', style: 'width: 130px; height: 32px; font-size: 12px;' });
        var clArfcnInput = E('input', { type: 'number', min: '0', max: '3279165', placeholder: 'EARFCN / NR-ARFCN', class: 'cbi-input-text', style: 'width: 150px; height: 32px; font-size: 12px;' });
        var clScsSel = E('select', { class: 'cbi-input-select', style: 'display: none; height: 32px; font-size: 12px; font-weight: 700; border-radius: 6px;' }, [
            E('option', { value: '' }, 'SCS (kHz)...'),
            E('option', { value: '15' }, '15 kHz'),
            E('option', { value: '30' }, '30 kHz'),
            E('option', { value: '60' }, '60 kHz'),
            E('option', { value: '120' }, '120 kHz')
        ]);
        var clBandInput = E('input', { type: 'number', min: '1', max: '512', placeholder: 'NR Band (vd: 78)', class: 'cbi-input-text', style: 'display: none; width: 120px; height: 32px; font-size: 12px;' });
        function syncManualClFields() {
            var isNr = (clRatSel.value === 'nr');
            clScsSel.style.display = isNr ? '' : 'none';
            clBandInput.style.display = isNr ? '' : 'none';
        }
        clRatSel.addEventListener('change', syncManualClFields);
        var clManualBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-size: 12px; font-weight: 700; padding: 5px 12px; border-radius: 6px;',
            click: function() {
                var r = clRatSel.value, p = clPciInput.value.trim(), a = clArfcnInput.value.trim(), s = clScsSel.value, b = clBandInput.value.trim();
                if (p === '' || a === '') { alert('Vui lòng nhập đầy đủ PCI và EARFCN/NR-ARFCN!'); return; }
                if (r === 'nr' && (!s || !b)) { alert('Khóa 5G NR bắt buộc chọn SCS (kHz) và NR Band!'); return; }
                callSetCellLock('lock', r, p, a, s, b, selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(res) {
                    ui.addNotification(null, E('p', [(res && res.message) || 'Đã gửi lệnh khóa trạm!']), (res && res.success === false) ? 'error' : 'info');
                    fetchCellSafe().catch(function() {});
                }).catch(function(err) {
                    ui.addNotification(null, E('p', ['❌ Lỗi khóa trạm: ' + err]), 'error');
                });
            }
        }, '📌 Khóa PCI Thủ Công');
        var manualCellLockBox = E('div', { style: 'margin-top: 10px; padding-top: 10px; border-top: 1px dashed #cbd5e1; display: flex; gap: 6px; flex-wrap: wrap; align-items: center;' }, [
            E('span', { style: 'font-size: 12px; font-weight: 750; color: #334155;' }, '🎯 Khóa Cell thủ công:'),
            clRatSel, clPciInput, clArfcnInput, clScsSel, clBandInput, clManualBtn
        ]);

        var cellInfoSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 14px; background: #fafafa; margin-bottom: 16px;' }, [
            E('div', { style: 'font-weight: 800; font-size: 14px; margin-bottom: 10px; color: #1e293b;' }, '📡 Thông Số Trạm BTS & Sóng 4G/5G Trực Tiếp:'),
            cellGridBox,
            cellActionBox,
            manualCellLockBox
        ]);

        var atCmdInput = E('input', {
            type: 'text',
            class: 'cbi-input-text',
            placeholder: 'Nhập lệnh AT (vd: ATI, AT+CSQ, AT+CEREG?, AT+CGDCONT?)...',
            style: 'width: 100%; height: 40px; font-weight: 800; font-family: monospace; border-radius: 6px; margin-bottom: 10px;'
        });

        var atRespBox = E('pre', {
            style: 'background: #0f172a; color: #38bdf8; padding: 16px; border-radius: 8px; font-family: monospace; font-size: 13px; line-height: 1.5; max-height: 360px; overflow-y: auto; white-space: pre-wrap; word-break: break-all;'
        }, 'Ready. Nhập lệnh AT hoặc nhấn "Kiểm Tra ATI" để kiểm tra modem.');

        function executeAtCommand(cmd) {
            var c = (cmd || atCmdInput.value).trim();
            if (!c) { alert('Vui lòng nhập lệnh AT!'); return; }
            atCmdInput.value = c;
            var selVal = (atPortSelect && atPortSelect.value && atPortSelect.value.indexOf('/dev/') === 0) ? atPortSelect.value : '';
            var actVal = (activePort && activePort.indexOf('/dev/') === 0) ? activePort : '';
            var targetP = selVal || actVal || '';
            atRespBox.textContent = '⏳ Đang gửi: ' + c + ' tới modem' + (targetP ? (' qua cổng ' + targetP) : ' (tự nhận diện cổng AT)') + '...';
            callSendAT(c, targetP, selectedIface || '', selectedCardId || '', selectedGenTag || '').then(function(r) {
                if (r && r.response) {
                    atRespBox.textContent = r.response;
                } else if (r && r.message) {
                    atRespBox.textContent = 'Phản hồi: ' + r.message;
                } else {
                    atRespBox.textContent = JSON.stringify(r, null, 2);
                }
                if (r && r.success === true && (!availablePorts || availablePorts.length === 0 || savedActivePort.indexOf('/dev/') !== 0)) {
                    Promise.all([
                        callGetPorts().catch(function() { return null; }),
                        callGetRfStatus().catch(function() { return null; })
                    ]).then(function(resArr) {
                        populatePortsFromResult(resArr[0], resArr[1]);
                    });
                }
            }).catch(function(err) {
                atRespBox.textContent = '❌ Lỗi gửi lệnh AT: ' + err;
            });
        }

        var sendAtActionBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-weight: 750; font-size: 13px; padding: 8px 20px; border-radius: 6px;',
            click: function() { executeAtCommand(); }
        }, '🚀 Gửi Lệnh AT');

        var atiCheckBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-weight: 750; font-size: 12.5px; padding: 6px 16px; border-radius: 6px; background: #059669; border-color: #059669;',
            click: function() { executeAtCommand('ATI'); }
        }, '🔍 Kiểm Tra ATI (Thông Tin Modem)');

        function detectCardVendorKey() {
            var v = ((rfStatus && rfStatus.vendor) || '').toLowerCase();
            var m = ((rfStatus && rfStatus.model) || currentCardModel || '').toLowerCase();
            var cid = (currentCardId || (rfStatus && rfStatus.card_id) || '').toLowerCase();
            var hint = v + ' ' + m + ' ' + cid;
            if (hint.indexOf('quectel') !== -1 || hint.indexOf('2c7c') !== -1 || /rm5|rg5|em1|em0|ec2/.test(hint)) return 'quectel';
            if (hint.indexOf('fibocom') !== -1 || hint.indexOf('fm350') !== -1 || hint.indexOf('l860') !== -1 || hint.indexOf('l850') !== -1 || hint.indexOf('xmm7') !== -1 || hint.indexOf('8087') !== -1 || hint.indexOf('fm150') !== -1 || hint.indexOf('fm160') !== -1 || hint.indexOf('0e8d:712') !== -1 || hint.indexOf('2cb7') !== -1 || hint.indexOf('1782') !== -1) return 'fibocom';
            if (hint.indexOf('sierra') !== -1 || hint.indexOf('1199') !== -1 || /em91|em75|mc74|dw58/.test(hint)) return 'sierra';
            if (hint.indexOf('simcom') !== -1 || hint.indexOf('1e0e') !== -1 || hint.indexOf('sim8') !== -1) return 'simcom';
            if (hint.indexOf('foxconn') !== -1 || hint.indexOf('t99w') !== -1) return 'foxconn';
            if (hint.indexOf('meig') !== -1 || hint.indexOf('2dee') !== -1 || hint.indexOf('slm') !== -1 || hint.indexOf('srm') !== -1) return 'meig';
            return 'generic';
        }
        var vendorPresetLabels = {
            quectel: 'Quectel (RM50x/RM52x/RG50x/EC2x)',
            fibocom: 'Fibocom (FM350-GL 5G / L860-GL & L850-GL XMM 4G)',
            sierra:  'Sierra Wireless (EM919x / EM7565 / DW58)',
            simcom:  'SIMCom (SIM8200 / SIM8202 / SIM7600)',
            meig:    'MeiG (SLM / SRM)',
            foxconn: 'Foxconn (T99W)',
            generic: 'Chuẩn 3GPP Chung (Mọi Card)'
        };
        var vendorCmdCatalog = {
            quectel: [
                { cmd: 'AT+QENG="servingcell"', label: '🔬 AT+QENG Serving Cell (4G/5G)' },
                { cmd: 'AT+QENG="neighbourcell"', label: '📡 AT+QENG Neighbour Cell' },
                { cmd: 'AT+QNWPREFCFG="mode_pref"', label: '📶 Mode 4G/5G (QNWPREFCFG)' },
                { cmd: 'AT+QNWPREFCFG="nr5g_band"', label: '⚡ Band 5G NR (Quectel)' },
                { cmd: 'AT+QNWPREFCFG="lte_band"', label: '⚡ Band 4G LTE (Quectel)' },
                { cmd: 'AT+QCAINFO', label: '🚀 AT+QCAINFO (Cộng gộp CA)' },
                { cmd: 'AT+QTEMP', label: '🌡️ AT+QTEMP (Nhiệt độ)' },
                { cmd: 'AT+QCFG="usbnet"', label: '🔌 USB Mode (QMI/MBIM/ECM)' },
                { cmd: 'AT+EGMR=0,5', label: '🪪 Serial Gốc (AT+EGMR=0,5)' }
            ],
            fibocom: [
                { cmd: 'AT+GTCCINFO?', label: '🔬 AT+GTCCINFO? (Cell 5G FM350)' },
                { cmd: 'AT+GTCAINFO?', label: '🚀 AT+GTCAINFO? (CA FM350)' },
                { cmd: 'AT+RSRP?', label: '📶 AT+RSRP? (Sóng L860/L850 XMM)' },
                { cmd: 'AT+XLEC?', label: '🚀 AT+XLEC? (Cộng gộp CA L860 XMM)' },
                { cmd: 'AT+XMCI=1', label: '🔬 AT+XMCI=1 (Serving Cell XMM)' },
                { cmd: 'AT+XACT?', label: '⚡ AT+XACT? (Band LTE L860/L850)' },
                { cmd: 'AT+XDNS?', label: '🌐 AT+XDNS? (DNS XMM)' },
                { cmd: 'AT+GTRAT?', label: '📶 AT+GTRAT? (Chế độ mạng)' },
                { cmd: 'AT+GTUSBMODE?', label: '🔌 AT+GTUSBMODE? (XMM/MBIM)' },
                { cmd: 'AT+MTSM=1', label: '🌡️ AT+MTSM=1 (Nhiệt độ)' },
                { cmd: 'AT+CFSN', label: '🪪 AT+CFSN (Serial Fibocom)' },
                { cmd: 'AT+CGPADDR', label: '🌐 AT+CGPADDR (IP WAN)' }
            ],
            sierra: [
                { cmd: 'AT!GSTATUS?', label: '🔬 AT!GSTATUS? (Trạng thái RF)' },
                { cmd: 'AT!NRINFO?', label: '🚀 AT!NRINFO? (Thông số 5G NR)' },
                { cmd: 'AT!LTECA?', label: '📶 AT!LTECA? (Cộng gộp LTE CA)' },
                { cmd: 'AT!BAND?', label: '⚡ AT!BAND? (Profile băng tần)' },
                { cmd: 'AT!USBCOMP?', label: '🔌 AT!USBCOMP? (USB Mode)' },
                { cmd: 'AT!PCINFO?', label: '🌡️ AT!PCINFO? (Nguồn & Nhiệt)' },
                { cmd: 'AT!NVSERIAL?', label: '🪪 AT!NVSERIAL? (Serial gốc)' }
            ],
            simcom: [
                { cmd: 'AT+CPSI?', label: '🔬 AT+CPSI? (Cell 4G/5G)' },
                { cmd: 'AT+CNMP?', label: '📶 AT+CNMP? (Mode 4G/5G)' },
                { cmd: 'AT+CNBP?', label: '⚡ AT+CNBP? (Band Config)' },
                { cmd: 'AT+CPMUTEMP', label: '🌡️ AT+CPMUTEMP (Nhiệt độ)' },
                { cmd: 'AT+CUSBPIDSWITCH?', label: '🔌 AT+CUSBPIDSWITCH? (USB)' }
            ],
            meig: [
                { cmd: 'AT+SGCELLINFO?', label: '🔬 AT+SGCELLINFO? (Cell Info)' },
                { cmd: 'AT+CGPADDR', label: '🌐 AT+CGPADDR (IP WAN)' },
                { cmd: 'AT+TEMP', label: '🌡️ AT+TEMP (Nhiệt độ)' }
            ],
            foxconn: [
                { cmd: 'AT^DEBUG?', label: '🔬 AT^DEBUG? (Cell Info)' },
                { cmd: 'AT+CGPADDR', label: '🌐 AT+CGPADDR (IP WAN)' },
                { cmd: 'AT^TEMP?', label: '🌡️ AT^TEMP? (Nhiệt độ)' }
            ],
            generic: [
                { cmd: 'AT+CGPADDR', label: '🌐 AT+CGPADDR (IP WAN)' },
                { cmd: 'AT+CREG?', label: '📡 AT+CREG? (Đăng ký mạng)' }
            ]
        };
        var vendorFilterSelect = E('select', {
            class: 'cbi-input-select',
            style: 'height: 30px; font-size: 12px; font-weight: 700; border-radius: 6px; max-width: 100%;'
        }, [
            E('option', { value: 'auto' }, '🔄 Tự động theo Card WWAN'),
            E('option', { value: 'quectel' }, 'Quectel (RM502Q / RM520N / RG500Q)'),
            E('option', { value: 'fibocom' }, 'Fibocom (FM350-GL / FM160)'),
            E('option', { value: 'sierra' }, 'Sierra Wireless (EM919x / EM7565)'),
            E('option', { value: 'simcom' }, 'SIMCom (SIM8200 / SIM8202)'),
            E('option', { value: 'meig' }, 'MeiG / Foxconn (SLM / T99W)')
        ]);
        var vendorCardBadge = E('span', { style: 'font-size: 12px; font-weight: 800; color: #0f766e; background: #ccfbf1; padding: 3px 10px; border-radius: 999px;' }, []);
        var atQuickCmds = E('div', { style: 'display: flex; gap: 6px; flex-wrap: wrap; margin-bottom: 12px;' }, []);
        function makeAtBtn(cmdStr, label, bg, fg, bd) {
            return E('button', {
                class: 'btn',
                style: 'font-size: 11.5px; padding: 4px 10px; font-weight: 700; background: ' + (bg || '#f8fafc') + '; color: ' + (fg || '#1e293b') + '; border: 1px solid ' + (bd || '#cbd5e1') + '; cursor: pointer; border-radius: 6px;',
                click: function() { executeAtCommand(cmdStr); }
            }, label);
        }
        function renderVendorQuickCmds() {
            var autoVendor = detectCardVendorKey();
            var activeVendor = (vendorFilterSelect.value && vendorFilterSelect.value !== 'auto') ? vendorFilterSelect.value : autoVendor;
            var cardTitle = currentCardModel ? (vendorPresetLabels[autoVendor].split(' ')[0] + ' ' + currentCardModel) : vendorPresetLabels[autoVendor];
            vendorCardBadge.textContent = '🏷️ Card đang gắn: ' + cardTitle;
            while (atQuickCmds.firstChild) atQuickCmds.removeChild(atQuickCmds.firstChild);
            var commonList = [
                ['ATI', '🔍 ATI (Hãng & FW)', '#ecfdf5', '#065f46', '#a7f3d0'],
                ['AT+CGMM', '🪪 AT+CGMM (Model)', '#ecfdf5', '#065f46', '#a7f3d0'],
                ['AT+CGMR', '🧬 AT+CGMR (Firmware)', '#ecfdf5', '#065f46', '#a7f3d0'],
                ['AT+CGSN', '🔢 AT+CGSN (IMEI)', '#ecfdf5', '#065f46', '#a7f3d0'],
                ['AT+ICCID', '💳 AT+ICCID (SIM)', '#eff6ff', '#1e40af', '#bfdbfe'],
                ['AT+CSQ', '📶 AT+CSQ (Sóng)', '#eff6ff', '#1e40af', '#bfdbfe'],
                ['AT+CPIN?', '📱 AT+CPIN? (PIN)', '#f8fafc', '#1e293b', '#cbd5e1'],
                ['AT+CEREG?', '📡 AT+CEREG? (4G)', '#f8fafc', '#1e293b', '#cbd5e1'],
                ['AT+C5GREG?', '📡 AT+C5GREG? (5G)', '#f8fafc', '#1e293b', '#cbd5e1'],
                ['AT+CGDCONT?', '🌐 AT+CGDCONT? (APN)', '#f8fafc', '#1e293b', '#cbd5e1'],
                ['AT+COPS?', '⚡ AT+COPS? (Nhà mạng)', '#f8fafc', '#1e293b', '#cbd5e1']
            ];
            commonList.forEach(function(item) {
                atQuickCmds.appendChild(makeAtBtn(item[0], item[1], item[2], item[3], item[4]));
            });
            var vCmds = vendorCmdCatalog[activeVendor] || vendorCmdCatalog.generic;
            vCmds.forEach(function(vc) {
                atQuickCmds.appendChild(makeAtBtn(vc.cmd, vc.label, '#fdf4ff', '#86198f', '#f0abfc'));
            });
            atQuickCmds.appendChild(E('button', {
                class: 'btn',
                style: 'font-size: 11.5px; padding: 4px 10px; font-weight: 700; background: #fff1f2; color: #9f1239; border: 1px solid #fecdd3; cursor: pointer; border-radius: 6px;',
                click: function() {
                    if (!confirm('Khởi động lại sóng & làm mới kết nối modem an toàn?')) return;
                    ui.addNotification(null, E('p', ['⏳ Đang yêu cầu khởi động lại sóng modem an toàn...']), 'info');
                    callRotateModemIP('').then(function(r) {
                        var ok = Boolean(r && r.success !== false);
                        ui.addNotification(null, E('p', [(r && r.message) || (ok ? '✅ Đã gửi lệnh khởi động lại sóng modem!' : '❌ Không thể reset sóng modem')]), ok ? 'info' : 'error');
                    }).catch(function(err) {
                        ui.addNotification(null, E('p', ['❌ Lỗi reset sóng modem: ' + err]), 'error');
                    });
                }
            }, '🔄 Reset Sóng Modem'));
        }
        vendorFilterSelect.addEventListener('change', renderVendorQuickCmds);
        onRfModelChanged = renderVendorQuickCmds;
        renderVendorQuickCmds();

        // 6. USB Composition, Dual-SIM Slot & USSD Console (v2.9.0-r224)
        var usbModeSelect = E('select', { class: 'cbi-input-select', style: 'height: 34px; font-weight: 700; border-radius: 6px;' }, [
            E('option', { value: 'mbim' }, 'MBIM (cdc_mbim)'),
            E('option', { value: 'qmi' }, 'QMI (qmi_wwan)'),
            E('option', { value: 'ecm' }, 'ECM (cdc_ether)'),
            E('option', { value: 'ncm' }, 'NCM (cdc_ncm)'),
            E('option', { value: 'rndis' }, 'RNDIS (rndis_host)')
        ]);
        var usbModeInfo = E('div', { style: 'font-size: 11.5px; color: #475569; margin-top: 6px;' }, 'Nhấn "Đọc Chế Độ" để kiểm tra driver kernel sẵn sàng trên router.');
        var usbReadBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 12px; font-weight: 700; padding: 5px 10px; border-radius: 6px;',
            click: function() {
                usbReadBtn.disabled = true;
                callGetUsbMode(selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(r) {
                    usbReadBtn.disabled = false;
                    if (!r || !r.success) { usbModeInfo.textContent = '⚠️ ' + ((r && r.message) || 'Không đọc được chế độ USB!'); return; }
                    var drvs = r.drivers || {};
                    var tags = Object.keys(drvs).map(function(k) { return k.toUpperCase() + (drvs[k] ? ' ✓' : ' ✗'); });
                    usbModeInfo.textContent = 'Driver: ' + tags.join(' · ') + (r.current_raw ? (' | ' + String(r.current_raw).replace(/\n+/g, ' ')) : '');
                }).catch(function(err) {
                    usbReadBtn.disabled = false;
                    usbModeInfo.textContent = '❌ Lỗi: ' + err;
                });
            }
        }, '🔍 Đọc Chế Độ');
        var usbSetBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-size: 12px; font-weight: 700; padding: 5px 12px; border-radius: 6px;',
            click: function() {
                var m = usbModeSelect.value;
                if (!confirm('Chuyển chế độ USB của card hiện tại sang [' + m.toUpperCase() + ']? Chỉ khởi động lại riêng card modem (không reboot router).')) return;
                usbSetBtn.disabled = true;
                callSetUsbMode(m, '1', selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(r) {
                    usbSetBtn.disabled = false;
                    ui.addNotification(null, E('p', [(r && r.message) || 'Đã chuyển chế độ USB!']), (r && r.success === false) ? 'error' : 'info');
                }).catch(function(err) {
                    usbSetBtn.disabled = false;
                    ui.addNotification(null, E('p', ['❌ Lỗi đổi USB mode: ' + err]), 'error');
                });
            }
        }, '🔄 Chuyển Chế Độ');
        var usbModeSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; background: #fafafa;' }, [
            E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 8px; color: #1e293b;' }, '🔌 Chế Độ Giao Tiếp USB (QMI/MBIM/ECM/NCM/RNDIS):'),
            E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap; align-items: center;' }, [usbModeSelect, usbReadBtn, usbSetBtn]),
            usbModeInfo
        ]);

        function makeSimBtn(slotNum) {
            return E('button', {
                class: 'btn cbi-button',
                style: 'font-size: 12px; font-weight: 750; padding: 6px 14px; border-radius: 6px; background: #eff6ff; color: #1e40af; border: 1px solid #bfdbfe;',
                click: function() {
                    if (!confirm('Chuyển sang khay SIM ' + slotNum + '? Cache ICCID/PIN cũ của card này sẽ bị xóa (không tự gửi lại PIN cũ).')) return;
                    callSwitchSimSlot(String(slotNum), selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(r) {
                        ui.addNotification(null, E('p', [(r && r.message) || ('Đã chuyển sang SIM ' + slotNum)]), (r && r.success === false) ? 'error' : 'info');
                    }).catch(function(err) {
                        ui.addNotification(null, E('p', ['❌ Lỗi chuyển SIM: ' + err]), 'error');
                    });
                }
            }, '💳 Chuyển sang SIM ' + slotNum);
        }
        var simSlotSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; background: #fafafa;' }, [
            E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 8px; color: #1e293b;' }, '💳 Chuyển Khay SIM Kép (Dual-SIM):'),
            E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap;' }, [makeSimBtn(1), makeSimBtn(2)]),
            E('div', { style: 'font-size: 11.5px; color: #64748b; margin-top: 6px;' }, '• Tự xóa cache ICCID & cờ chốt PIN cũ khi đổi khay.')
        ]);

        var ussdInput = E('input', { type: 'text', class: 'cbi-input-text', placeholder: '*101#, *102# hoặc số trả lời menu...', style: 'width: 210px; height: 34px; font-weight: 700; font-family: monospace;' });
        var ussdOutBox = E('pre', { style: 'margin-top: 8px; padding: 8px 10px; background: #0f172a; color: #a7f3d0; border-radius: 6px; font-size: 12px; white-space: pre-wrap; max-height: 140px; overflow-y: auto;' }, 'Sẵn sàng gửi USSD (không ghi log nội dung).');
        function runUssd(code, act) {
            ussdOutBox.textContent = (act === 'cancel') ? '⏳ Đang đóng phiên USSD...' : ('⏳ Đang gửi USSD: ' + code + '...');
            callSendUSSD(code || '', act || 'send', selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(r) {
                if (!r) { ussdOutBox.textContent = 'Không có phản hồi.'; return; }
                var tag = r.session_active ? ' [Phiên đang mở — nhập số menu để trả lời]' : ' [Phiên đã đóng]';
                ussdOutBox.textContent = (r.response || r.message || JSON.stringify(r)) + tag;
            }).catch(function(err) {
                ussdOutBox.textContent = '❌ Lỗi USSD: ' + err;
            });
        }
        var ussdSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; background: #fafafa;' }, [
            E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 8px; color: #1e293b;' }, '📞 Bàn Phím USSD Nhà Mạng:'),
            E('div', { style: 'display: flex; gap: 6px; flex-wrap: wrap; align-items: center;' }, [
                ussdInput,
                E('button', { class: 'btn cbi-button cbi-button-action', style: 'font-size: 12px; font-weight: 700; padding: 5px 12px;', click: function() { runUssd(ussdInput.value.trim(), 'send'); } }, 'Gửi'),
                E('button', { class: 'btn', style: 'font-size: 11.5px; font-weight: 700; padding: 4px 8px;', click: function() { ussdInput.value = '*101#'; runUssd('*101#', 'send'); } }, '*101#'),
                E('button', { class: 'btn', style: 'font-size: 11.5px; font-weight: 700; padding: 4px 8px;', click: function() { ussdInput.value = '*102#'; runUssd('*102#', 'send'); } }, '*102#'),
                E('button', { class: 'btn', style: 'font-size: 11.5px; font-weight: 700; padding: 4px 8px; background: #fef2f2; color: #991b1b; border: 1px solid #fecaca;', click: function() { runUssd('', 'cancel'); } }, 'Kết thúc phiên')
            ]),
            ussdOutBox
        ]);

        var modemOverviewHeader = E('div', {
            style: (savedActivePort.indexOf('/dev/') === -1)
                ? 'background: #fef2f2; border: 1.5px solid #fecaca; border-radius: 8px; padding: 14px; margin-bottom: 16px; display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 10px;'
                : (atProbeVerified
                    ? 'background: #f0fdf4; border: 1.5px solid #bbf7d0; border-radius: 8px; padding: 14px; margin-bottom: 16px; display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 10px;'
                    : 'background: #fffbeb; border: 1.5px solid #fde68a; border-radius: 8px; padding: 14px; margin-bottom: 16px; display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 10px;')
        }, [
            E('div', {}, [
                E('div', { style: 'font-weight: 800; font-size: 14px; color: ' + ((savedActivePort.indexOf('/dev/') === -1) ? '#991b1b;' : (atProbeVerified ? '#166534;' : '#92400e;')) }, [
                    headerStatusTitle,
                    activePortDisplay
                ]),
                cardIdentityEl,
                cardSelectorWrap,
                dialerStateBadge,
                E('div', { style: 'font-size: 12.5px; color: #15803d; margin-top: 3px;' }, '• Tự động thẩm định qua lệnh ATI & khóa cài đặt (cổng AT, băng tần, Cell Lock, IMEI gốc) theo từng card WWAN.')
            ]),
            atiCheckBtn
        ]);

        var atTerminalSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 14px; background: #fafafa; margin-top: 16px;' }, [
            E('div', { style: 'display: flex; align-items: center; justify-content: space-between; flex-wrap: wrap; gap: 8px; margin-bottom: 8px;' }, [
                E('div', { style: 'font-weight: 800; font-size: 14px; color: #1e293b;' }, '💻 Console Gửi Lệnh AT & ATI Theo Card WWAN:'),
                E('div', { style: 'display: flex; align-items: center; gap: 8px; flex-wrap: wrap;' }, [
                    vendorCardBadge,
                    vendorFilterSelect
                ])
            ]),
            E('div', { style: 'font-size: 12.5px; color: #64748b; font-weight: 600; margin-bottom: 8px;' }, 'Phím tắt lệnh ATI chung & lệnh chuyên sâu tương ứng với card WWAN đang gắn (1-Click gửi ngay):'),
            atQuickCmds,
            atCmdInput,
            E('div', { style: 'display: flex; gap: 8px; margin-bottom: 14px;' }, [ sendAtActionBtn ]),
            atRespBox
        ]);

        // [r225] Hardware GPIO Power Recovery + Quectel 5G LAN / Read-Only AT Presets + Optional lpac eSIM Discovery
        var pwrInfoEl = E('div', { style: 'font-size: 12px; color: #475569; margin-bottom: 8px;' }, ['Nhấn "Kiểm Tra" để xem hồ sơ nguồn GPIO theo board.']);
        var pwrCheckBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 12px; font-weight: 700;',
            click: function() {
                callGetPowerCaps(selectedIface || '', selectedCardId || '', savedActivePort || '').then(function(res) {
                    if (!res || !res.supported) {
                        pwrInfoEl.textContent = 'Board (' + ((res && res.board_id) || '?') + ') chưa có hồ sơ GPIO an toàn cho khe ' + ((res && res.slot_id) || '?') + '.';
                        return;
                    }
                    pwrInfoEl.textContent = 'Rail: ' + res.rail_id + ' (' + res.control_kind + ') | Dùng chung: ' + (res.shared_rail_occupied ? ('CÓ — ' + res.shared_slots) : 'Không') + ' | Cooldown: ' + (res.cooldown_remaining_s || 0) + 's';
                }).catch(function(e) { pwrInfoEl.textContent = 'Lỗi: ' + String(e); });
            }
        }, '🔎 Kiểm Tra');
        var pwrCycleBtn = E('button', {
            class: 'btn cbi-button cbi-button-negative',
            style: 'font-size: 12px; font-weight: 700;',
            click: function() {
                var ack = window.confirm('Thực hiện chu kỳ nguồn cứng (GPIO/Reset) cho khe modem đang chọn?');
                if (!ack) return;
                callHardPowerCycle('1', '', selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(res) {
                    pwrInfoEl.textContent = (res && res.message) || JSON.stringify(res);
                }).catch(function(e) { pwrInfoEl.textContent = 'Lỗi: ' + String(e); });
            }
        }, '⚡ Cắt Nguồn Cứng');
        var powerGpioSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; background: #fafafa;' }, [
            E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 6px; color: #1e293b;' }, ['🔌 Nguồn Cứng GPIO Theo Board (r226):']),
            pwrInfoEl,
            E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap;' }, [pwrCheckBtn, pwrCycleBtn])
        ]);

        var presetSel = E('select', { class: 'cbi-input-select', style: 'height: 32px; font-size: 12px; border-radius: 6px;' }, [
            E('option', { value: 'read_firmware' }, ['Firmware / ATI']),
            E('option', { value: 'read_signal_quality' }, ['Chất lượng sóng']),
            E('option', { value: 'read_registration' }, ['Trạng thái đăng ký']),
            E('option', { value: 'read_ca_info' }, ['Carrier Aggregation']),
            E('option', { value: 'read_usb_mode' }, ['Chế độ USB hiện tại']),
            E('option', { value: 'read_sim_slot' }, ['Khay SIM hiện tại']),
            E('option', { value: 'read_temp_volt' }, ['Nhiệt độ / Điện áp'])
        ]);
        var presetRunBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-size: 12px; font-weight: 700;',
            click: function() {
                callRunAtPreset(presetSel.value, selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(res) {
                    atRespBox.textContent = (res && res.success) ? ('[' + res.vendor + ' ' + res.command + ']\n' + (res.response || '')) : ((res && res.message) || 'Không hỗ trợ');
                }).catch(function(e) { atRespBox.textContent = 'Lỗi preset: ' + String(e); });
            }
        }, '▶ Chạy');
        var lan5gStatusEl = E('span', { style: 'font-size: 12px; color: #475569;' }, ['Quectel 5G LAN: --']);
        var lan5gCheckBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 12px;',
            click: function() {
                callGet5gLan(selectedIface || '', selectedCardId || '', savedActivePort || '').then(function(res) {
                    lan5gStatusEl.textContent = (res && res.supported) ? ('Quectel 5G LAN: ' + (res.enabled ? 'BẬT' : 'TẮT')) : 'Quectel 5G LAN: Không hỗ trợ';
                }).catch(function() { lan5gStatusEl.textContent = 'Quectel 5G LAN: Lỗi'; });
            }
        }, 'Kiểm tra');
        var lan5gToggleBtn = E('button', {
            class: 'btn cbi-button cbi-button-apply',
            style: 'font-size: 12px;',
            click: function() {
                var want = (lan5gStatusEl.textContent.indexOf('BẬT') !== -1) ? '0' : '1';
                callSet5gLan(want, selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(res) {
                    lan5gStatusEl.textContent = (res && res.success) ? ('Quectel 5G LAN: ' + (res.enabled ? 'BẬT' : 'TẮT')) : ((res && res.message) || 'Lỗi');
                }).catch(function(e) { lan5gStatusEl.textContent = 'Lỗi: ' + String(e); });
            }
        }, 'Bật/Tắt');
        var presetLanSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; background: #fafafa;' }, [
            E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 6px; color: #1e293b;' }, ['🧰 Chẩn Đoán An Toàn & 5G LAN:']),
            E('div', { style: 'display: flex; gap: 6px; align-items: center; flex-wrap: wrap; margin-bottom: 8px;' }, [presetSel, presetRunBtn]),
            E('div', { style: 'display: flex; gap: 6px; align-items: center; flex-wrap: wrap;' }, [lan5gStatusEl, lan5gCheckBtn, lan5gToggleBtn])
        ]);

        var esimInfoEl = E('div', { style: 'font-size: 12px; color: #475569; margin-bottom: 8px;' }, ['Nhấn "Quét eSIM" để kiểm tra chip eUICC (yêu cầu gói tùy chọn lpac).']);
        var esimScanBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 12px; font-weight: 700;',
            click: function() {
                callGetEsimState(selectedIface || '', selectedCardId || '', savedActivePort || '').then(function(res) {
                    if (!res || !res.installed) {
                        esimInfoEl.textContent = 'Chưa cài gói lpac (tùy chọn eSIM) trên router.';
                        return;
                    }
                    esimInfoEl.textContent = res.eid ? ('EID: ' + res.eid) : 'Không đọc được EID chip eUICC trên cổng AT hiện tại.';
                }).catch(function(e) { esimInfoEl.textContent = 'Lỗi: ' + String(e); });
            }
        }, '📶 Quét eSIM (lpac)');
        var esimSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; background: #fafafa;' }, [
            E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 6px; color: #1e293b;' }, ['💳 eSIM / eUICC (lpac Tùy Chọn):']),
            esimInfoEl,
            E('div', { style: 'display: flex; gap: 8px;' }, [esimScanBtn])
        ]);

        // [r230] 1. Dual-SIM Smart Failover & Daily/Monthly Data Traffic Quota (0-flash-wear)
        var tqSummaryEl = E('div', { style: 'font-size: 12px; color: #0f172a; margin-bottom: 8px; padding: 7px 10px; border-radius: 6px; background: #ffffff; border: 1px solid #e2e8f0;' }, ['Đang tải lưu lượng Ngày / Tháng...']);
        var tqAutoSimChk = E('input', { type: 'checkbox' });
        var tqPriSimSel = E('select', { class: 'cbi-input-select', style: 'height: 30px; font-size: 12px;' }, [
            E('option', { value: '1' }, ['SIM 1']),
            E('option', { value: '2' }, ['SIM 2'])
        ]);
        var tqFoMinIn = E('input', { type: 'number', min: '1', max: '60', value: '3', class: 'cbi-input-text', style: 'width: 64px; height: 30px; font-size: 12px;' });
        var tqFbMinIn = E('input', { type: 'number', min: '0', max: '1440', value: '30', class: 'cbi-input-text', style: 'width: 72px; height: 30px; font-size: 12px;' });
        var tqDayLimIn = E('input', { type: 'number', min: '0', value: '0', placeholder: '0 = tắt', class: 'cbi-input-text', style: 'width: 92px; height: 30px; font-size: 12px;' });
        var tqMonLimIn = E('input', { type: 'number', min: '0', value: '0', placeholder: '0 = tắt', class: 'cbi-input-text', style: 'width: 98px; height: 30px; font-size: 12px;' });
        var tqAlertPctIn = E('input', { type: 'number', min: '50', max: '100', value: '80', class: 'cbi-input-text', style: 'width: 62px; height: 30px; font-size: 12px;' });
        var tqSwQuotaChk = E('input', { type: 'checkbox' });
        var tqTgChk = E('input', { type: 'checkbox', checked: true });
        function refreshSmartSimQuota() {
            var curIf = selectedIface || curIfaceName || '';
            callGetTrafficQuota(curIf).then(function(r) {
                if (!r || !r.success) return;
                var dLim = Number(r.daily_limit_mb || 0);
                var mLim = Number(r.monthly_limit_mb || 0);
                var dTxt = 'Hôm nay (' + (r.day_date || '--') + '): ' + (r.day_mb || '0') + ' MB' + (dLim > 0 ? (' / ' + dLim + ' MB') : '');
                var mTxt = 'Tháng (' + (r.mon_date || '--') + '): ' + (r.mon_mb || '0') + ' MB' + (mLim > 0 ? (' / ' + mLim + ' MB') : '');
                tqSummaryEl.textContent = '📊 ' + dTxt + '  •  ' + mTxt + '  •  SIM đang dùng: SIM ' + (r.active_sim || '1');
                tqAutoSimChk.checked = (Number(r.auto_sim_failover) === 1);
                tqPriSimSel.value = String(r.primary_sim || '1');
                tqFoMinIn.value = String(r.failover_min || 3);
                tqFbMinIn.value = String(r.failback_min !== undefined ? r.failback_min : 30);
                tqDayLimIn.value = String(dLim);
                tqMonLimIn.value = String(mLim);
                tqAlertPctIn.value = String(r.alert_pct || 80);
                tqSwQuotaChk.checked = (Number(r.switch_on_quota) === 1);
                tqTgChk.checked = (Number(r.tg_alert) !== 0);
            }).catch(function() {
                tqSummaryEl.textContent = 'Chưa đọc được thống kê lưu lượng.';
            });
        }
        var tqSaveBtn = E('button', {
            class: 'btn cbi-button cbi-button-apply',
            style: 'font-size: 12px; font-weight: 750;',
            click: function() {
                var curIf = selectedIface || curIfaceName || '';
                callSaveSmartSimQuota(
                    curIf,
                    tqAutoSimChk.checked ? '1' : '0',
                    tqPriSimSel.value,
                    String(tqFoMinIn.value || '3'),
                    String(tqFbMinIn.value || '30'),
                    tqSwQuotaChk.checked ? '1' : '0',
                    String(tqDayLimIn.value || '0'),
                    String(tqMonLimIn.value || '0'),
                    String(tqAlertPctIn.value || '80'),
                    tqTgChk.checked ? '1' : '0'
                ).then(function(r) {
                    ui.addNotification(null, E('p', [(r && r.message) || 'Đã lưu cấu hình Dual-SIM & Định mức Data!']), (r && r.success === false) ? 'error' : 'info');
                    refreshSmartSimQuota();
                }).catch(function(e) { ui.addNotification(null, E('p', ['❌ Lỗi lưu cấu hình: ' + String(e)]), 'error'); });
            }
        }, '💾 Lưu Cấu Hình');
        var tqResetDayBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 11.5px;',
            click: function() {
                if (!confirm('Đặt lại bộ đếm dung lượng Hôm nay về 0 MB?')) return;
                callResetTrafficQuota(selectedIface || curIfaceName || '', 'day').then(function(r) {
                    ui.addNotification(null, E('p', [(r && r.message) || 'Đã đặt lại bộ đếm ngày!']), 'info');
                    refreshSmartSimQuota();
                }).catch(function() {});
            }
        }, '🧹 Reset Ngày');
        var tqResetAllBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 11.5px;',
            click: function() {
                if (!confirm('Đặt lại toàn bộ bộ đếm Ngày & Tháng về 0 MB?')) return;
                callResetTrafficQuota(selectedIface || curIfaceName || '', 'all').then(function(r) {
                    ui.addNotification(null, E('p', [(r && r.message) || 'Đã đặt lại toàn bộ bộ đếm!']), 'info');
                    refreshSmartSimQuota();
                }).catch(function() {});
            }
        }, '🧹 Reset Tất Cả');
        var smartSimQuotaSection = E('div', { style: 'border: 1px solid #bae6fd; border-radius: 8px; padding: 12px 14px; background: #f0f9ff; margin-bottom: 14px;' }, [
            E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 6px; color: #0369a1;' }, ['📊 Dual-SIM Thông Minh (Tự Chuyển SIM) & Định Mức Data Ngày/Tháng:']),
            tqSummaryEl,
            E('div', { style: 'display: flex; flex-wrap: wrap; gap: 10px; align-items: center; font-size: 12px; color: #334155; margin-bottom: 8px;' }, [
                E('label', { style: 'display: inline-flex; align-items: center; gap: 5px; font-weight: 700;' }, [tqAutoSimChk, 'Tự chuyển SIM dự phòng']),
                E('span', {}, ['SIM chính:']), tqPriSimSel,
                E('span', {}, ['Mất mạng (phút):']), tqFoMinIn,
                E('span', {}, ['Quay về SIM chính (phút, 0=tắt):']), tqFbMinIn
            ]),
            E('div', { style: 'display: flex; flex-wrap: wrap; gap: 10px; align-items: center; font-size: 12px; color: #334155; margin-bottom: 8px;' }, [
                E('span', {}, ['Giới hạn Ngày (MB):']), tqDayLimIn,
                E('span', {}, ['Tháng (MB):']), tqMonLimIn,
                E('span', {}, ['Cảnh báo (%):']), tqAlertPctIn,
                E('label', { style: 'display: inline-flex; align-items: center; gap: 5px;' }, [tqSwQuotaChk, 'Hết data tự đổi SIM']),
                E('label', { style: 'display: inline-flex; align-items: center; gap: 5px;' }, [tqTgChk, 'Báo Telegram'])
            ]),
            E('div', { style: 'display: flex; flex-wrap: wrap; gap: 8px;' }, [tqSaveBtn, tqResetDayBtn, tqResetAllBtn])
        ]);

        // [r230] 2. 1-Click Line Diagnostics (Ping / Jitter / CGNAT / MTU / DNS) & Optional GNSS/GPS
        var netDiagOutEl = E('div', { style: 'font-size: 12px; color: #334155; margin-top: 6px; font-family: monospace; white-space: pre-wrap;' }, ['Nhấn nút để kiểm tra Ping, Jitter, CGNAT, IPv6, phân mảnh MTU & DNS trên card hiện tại.']);
        var netDiagBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-size: 12px; font-weight: 750;',
            click: function() {
                netDiagBtn.disabled = true;
                netDiagBtn.textContent = '⏳ Đang đo đường truyền...';
                callRunNetDiag(selectedIface || curIfaceName || '').then(function(r) {
                    netDiagBtn.disabled = false;
                    netDiagBtn.textContent = '🩺 Chẩn Đoán Đường Truyền (1-Click)';
                    if (!r || !r.success) {
                        netDiagOutEl.textContent = 'Không đo được đường truyền.';
                        return;
                    }
                    var mtuLbl = r.mtu_probe === 'ok' ? 'OK (DF Không phân mảnh)' :
                        (r.mtu_probe === 'ok_large_pkt' ? 'OK (Gói lớn thông suốt)' :
                        (r.mtu_probe === 'fragmented' ? '⚠️ Bị phân mảnh — nên hạ MTU' :
                        (r.mtu_probe === 'probe_fail' ? '⚠️ Gói lớn không thông — thử hạ MTU 1420' : 'Chưa rõ')));
                    netDiagOutEl.textContent =
                        'Iface: ' + (r.iface || '--') + ' (' + (r.netdev || '--') + ')\n' +
                        'IPv4: ' + (r.ipv4 || '--') + (r.is_cgnat ? ' [⚠️ CGNAT]' : ' [🌐 Public]') + ' | IPv6: ' + (r.ipv6 || 'Không có') + '\n' +
                        'Ping 1.1.1.1: ' + (r.ping_avg_ms || '--') + ' ms | Jitter: ' + (r.jitter_ms || '--') + ' ms | Mất gói: ' + (r.loss_pct || '--') + '%\n' +
                        'MTU: ' + (r.mtu || '--') + ' (' + mtuLbl + ') | DNS: ' + (r.dns_ok ? '✅ OK' : '❌ Lỗi');
                }).catch(function(e) {
                    netDiagBtn.disabled = false;
                    netDiagBtn.textContent = '🩺 Chẩn Đoán Đường Truyền (1-Click)';
                    netDiagOutEl.textContent = 'Lỗi chẩn đoán: ' + String(e);
                });
            }
        }, '🩺 Chẩn Đoán Đường Truyền (1-Click)');

        var gnssOutEl = E('div', { style: 'font-size: 12px; color: #475569; margin-top: 6px;' }, ['GNSS/GPS: Chưa đọc (chỉ bật khi card có ăng-ten GPS/GNSS).']);
        function renderGnssResult(r) {
            gnssOutEl.innerHTML = '';
            if (!r || !r.success) {
                gnssOutEl.appendChild(E('span', {}, [(r && r.message) || 'Không đọc được GNSS.']));
                return;
            }
            if (!r.supported) {
                gnssOutEl.appendChild(E('span', {}, [r.message || 'Card không hỗ trợ GNSS qua AT.']));
                return;
            }
            if (r.fix && r.lat && r.lon) {
                var mapsUrl = 'https://maps.google.com/?q=' + encodeURIComponent(String(r.lat) + ',' + String(r.lon));
                gnssOutEl.appendChild(E('span', {}, [
                    '✅ Fix (' + (r.vendor || 'modem') + '): ' + r.lat + ', ' + r.lon +
                    (r.alt ? (' | Cao: ' + r.alt + 'm') : '') +
                    (r.speed_kmh ? (' | Tốc độ: ' + r.speed_kmh + ' km/h') : '') +
                    (r.sats ? (' | Vệ tinh: ' + r.sats) : '') + ' '
                ]));
                gnssOutEl.appendChild(E('a', { href: mapsUrl, target: '_blank', rel: 'noopener noreferrer', style: 'font-weight: 700; color: #1d4ed8;' }, ['📍 Mở Google Maps']));
            } else {
                gnssOutEl.appendChild(E('span', {}, ['🛰️ GNSS (' + (r.vendor || 'modem') + '): ' + (r.enabled ? 'ĐANG BẬT — Chưa khóa vệ tinh (No Fix)' : 'ĐANG TẮT')]));
            }
        }
        var gnssReadBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 11.5px; font-weight: 700;',
            click: function() {
                callGetGnssInfo(selectedIface || '', selectedCardId || '', savedActivePort || '').then(renderGnssResult).catch(function(e) { gnssOutEl.textContent = 'Lỗi GNSS: ' + String(e); });
            }
        }, '🛰️ Đọc GPS');
        var gnssOnBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 11.5px;',
            click: function() {
                callSetGnssState('1', selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(r) {
                    ui.addNotification(null, E('p', [(r && r.message) || 'Đã bật GNSS!']), (r && r.success === false) ? 'error' : 'info');
                }).catch(function(e) { ui.addNotification(null, E('p', ['Lỗi: ' + String(e)]), 'error'); });
            }
        }, 'Bật GPS');
        var gnssOffBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 11.5px;',
            click: function() {
                callSetGnssState('0', selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(r) {
                    ui.addNotification(null, E('p', [(r && r.message) || 'Đã tắt GNSS!']), (r && r.success === false) ? 'error' : 'info');
                }).catch(function(e) { ui.addNotification(null, E('p', ['Lỗi: ' + String(e)]), 'error'); });
            }
        }, 'Tắt GPS');
        var netDiagGnssSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; background: #fafafa;' }, [
            E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 6px; color: #1e293b;' }, ['🩺 Chẩn Đoán Mạng & Định Vị GPS/GNSS:']),
            E('div', { style: 'display: flex; gap: 6px; flex-wrap: wrap; align-items: center;' }, [netDiagBtn, gnssReadBtn, gnssOnBtn, gnssOffBtn]),
            netDiagOutEl,
            gnssOutEl
        ]);

        // [r230] 3. Per-Card Independent Multi-Modem Tuning (APN / PDP IPv4v6 / MTU) & Soft Bus Unbind/Rebind
        var cardApnIn = E('input', { type: 'text', placeholder: 'Để trống = tự động', class: 'cbi-input-text', style: 'width: 140px; height: 30px; font-size: 12px;' });
        var cardPdpSel = E('select', { class: 'cbi-input-select', style: 'height: 30px; font-size: 12px;' }, [
            E('option', { value: 'ipv4v6' }, ['IPv4 + IPv6 (Dual)']),
            E('option', { value: 'ipv4' }, ['Chỉ IPv4']),
            E('option', { value: 'ipv6' }, ['Chỉ IPv6'])
        ]);
        var cardMtuIn = E('input', { type: 'number', min: '1280', max: '1500', value: '1460', class: 'cbi-input-text', style: 'width: 78px; height: 30px; font-size: 12px;' });
        var cardNetLbl = E('span', { style: 'font-size: 11.5px; color: #64748b;' }, ['Interface: --']);
        function refreshCardNetConfig() {
            var curIf = selectedIface || curIfaceName || '';
            callGetCardNetConfig(curIf).then(function(r) {
                if (!r || !r.success) return;
                cardNetLbl.textContent = 'Card/Iface: ' + (r.iface || '--') + ' (' + (r.proto || 'duydoan5g') + ')';
                cardApnIn.value = r.apn || '';
                cardPdpSel.value = r.pdptype || 'ipv4v6';
                cardMtuIn.value = String(r.mtu || '1460');
            }).catch(function() {});
        }
        var cardNetSaveBtn = E('button', {
            class: 'btn cbi-button cbi-button-apply',
            style: 'font-size: 12px; font-weight: 750;',
            click: function() {
                var curIf = selectedIface || curIfaceName || '';
                callSaveCardNetConfig(curIf, String(cardApnIn.value || '').trim(), cardPdpSel.value, String(cardMtuIn.value || '1460')).then(function(r) {
                    ui.addNotification(null, E('p', [(r && r.message) || 'Đã lưu cấu hình riêng cho card!']), (r && r.success === false) ? 'error' : 'info');
                }).catch(function(e) { ui.addNotification(null, E('p', ['❌ Lỗi lưu APN/MTU: ' + String(e)]), 'error'); });
            }
        }, '💾 Áp Dụng Cho Card Này');
        var softRebindBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 12px; font-weight: 700; background: #fff7ed; color: #9a3412; border: 1px solid #fdba74;',
            click: function() {
                if (!confirm('Reset mềm trình điều khiển Bus USB/PCIe (Unbind -> Rebind) chỉ riêng cho card modem này? Không reboot router và không ảnh hưởng các card khác.')) return;
                softRebindBtn.disabled = true;
                callSoftBusRebind(selectedIface || '', selectedCardId || '', savedActivePort || '', selectedGenTag || '').then(function(r) {
                    softRebindBtn.disabled = false;
                    ui.addNotification(null, E('p', [(r && r.message) || 'Đã Reset mềm Bus!']), (r && r.success === false) ? 'error' : 'info');
                }).catch(function(e) {
                    softRebindBtn.disabled = false;
                    ui.addNotification(null, E('p', ['❌ Lỗi Reset mềm Bus: ' + String(e)]), 'error');
                });
            }
        }, '🔌 Reset Mềm Bus (USB/PCIe)');
        var cardTuningSection = E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; background: #fafafa;' }, [
            E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 6px; color: #1e293b;' }, ['🎛️ Tinh Chỉnh Riêng Từng Card (Multi-Modem) & Reset Bus:']),
            E('div', { style: 'margin-bottom: 6px;' }, [cardNetLbl]),
            E('div', { style: 'display: flex; flex-wrap: wrap; gap: 6px; align-items: center; font-size: 12px; margin-bottom: 8px;' }, [
                E('span', {}, ['APN:']), cardApnIn,
                E('span', {}, ['PDP:']), cardPdpSel,
                E('span', {}, ['MTU:']), cardMtuIn
            ]),
            E('div', { style: 'display: flex; flex-wrap: wrap; gap: 8px;' }, [cardNetSaveBtn, softRebindBtn])
        ]);

        var modemChildren = ctx.embeddedInMergedTab ? [] : [
            E('h3', { style: 'margin-top: 0; font-size: 18px; font-weight: 800; color: #1e293b; border-bottom: 1px solid #f1f5f9; padding-bottom: 10px;' }, '📶 Modem 5G, Băng Tần & Lệnh AT')
        ];
        modemChildren.push(
            modemOverviewHeader,
            cellInfoSection,
            smartSimQuotaSection,
            E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 14px; background: #fafafa; margin-bottom: 14px;' }, [
                E('div', { style: 'font-weight: 800; font-size: 14px; margin-bottom: 6px; color: #1e293b;' }, '⚡ Khóa Băng Tần 5G/4G Tối Ưu Tốc Độ:'),
                bandPresetSelect,
                applyBandBtn,
                E('div', { style: 'border-top: 1px dashed #cbd5e1; margin: 12px 0 10px 0; padding-top: 10px;' }, [
                    E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 8px; color: #0f172a;' }, '🎛️ Chọn Chế Độ Mạng & Băng Tần Thủ Công (Band Picker):'),
                    E('div', { style: 'display: flex; align-items: center; gap: 10px; flex-wrap: wrap; margin-bottom: 10px;' }, [
                        E('span', { style: 'font-size: 12.5px; font-weight: 700; color: #334155;' }, 'Chế độ RAT:'),
                        ratModeSelect
                    ]),
                    E('div', { style: 'font-size: 12px; font-weight: 750; color: #1e40af; margin-bottom: 5px;' }, '4G LTE Bands:'),
                    lteBandWrap,
                    nrBandLabel,
                    nrBandWrap,
                    splitSaNsaRow,
                    nsaNrBandLabel,
                    nsaNrBandWrap,
                    bandStateInfo,
                    E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap;' }, [ readBandBtn, applyCustomBandBtn, resetAllBandBtn ])
                ])
            ]),
            E('div', { style: 'border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; background: #fafafa; margin-bottom: 14px;' }, [
                E('div', { style: 'font-weight: 800; font-size: 13.5px; margin-bottom: 8px; color: #1e293b;' }, '📲 Tự Đổi IMEI Modem (Kháng Chặn & Né Giới Hạn):'),
                E('div', { style: 'display: flex; gap: 8px; align-items: center; flex-wrap: wrap;' }, [ imeiInput, genImeiBtn, applyImeiBtn, restoreImeiBtn ])
            ]),
            E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(290px, 1fr)); gap: 12px; margin-bottom: 14px;' }, [
                ttlSection,
                ifaceNameSection,
                ifaceSection,
                atPortSection
            ]),
            E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(290px, 1fr)); gap: 12px; margin-bottom: 14px;' }, [
                usbModeSection,
                simSlotSection,
                ussdSection
            ]),
            E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(290px, 1fr)); gap: 12px; margin-bottom: 14px;' }, [
                powerGpioSection,
                presetLanSection,
                esimSection
            ]),
            E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(310px, 1fr)); gap: 12px; margin-bottom: 14px;' }, [
                netDiagGnssSection,
                cardTuningSection
            ]),
            atTerminalSection,
            pwRedirectBanner
        );

        var modemTabContent = E('div', {
            class: ctx.embeddedInMergedTab ? '' : 'cbi-section',
            style: ctx.embeddedInMergedTab ? 'display: none;' : 'display: none; padding: 20px; background: #ffffff; border-radius: 10px; border: 1px solid #e2e8f0;'
        }, modemChildren);
        var cellLoaded = false;
        modemTabContent._onShow = function() {
            refreshDialerStateBadge(selectedIface);
            refreshSmartSimQuota();
            refreshCardNetConfig();
            if (!cellLoaded) {
                cellLoaded = true;
                fetchCellSafe();
            }
        };
        return modemTabContent;
    }
});
// [/VERIFIED-GOLDEN]
