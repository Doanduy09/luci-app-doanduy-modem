// DOANDUY Auto Multi-WAN & Bandwidth Aggregation Tab (v2.4.0 - Strict TextNode XSS-Safe)
'use strict';
'require baseclass';
'require rpc';
'require ui';

var callMwanStatus    = rpc.declare({ object: 'doanduy.mwan', method: 'status', expect: {} });
var callMwanToggle    = rpc.declare({ object: 'doanduy.mwan', method: 'toggle', params: ['enabled'], expect: {} });
var callMwanSetMode   = rpc.declare({ object: 'doanduy.mwan', method: 'setConfig', params: ['mode'], expect: {} });
var callMwanSetWeights = rpc.declare({ object: 'doanduy.mwan', method: 'setConfig', params: ['weights'], expect: {} });
var callMwanSetConfig = rpc.declare({ object: 'doanduy.mwan', method: 'setConfig', params: ['mode', 'ipv6_mode', 'mss_clamp', 'auto_lan_shift', 'game_wan', 'bank_wan', 'banking_hold_sec', 'game_hosts', 'banking_hosts', 'weights'], expect: {} });
var callMwanScanWifi  = rpc.declare({ object: 'doanduy.mwan', method: 'scanWifi', expect: {} });
var callMwanSetWifi   = rpc.declare({ object: 'doanduy.mwan', method: 'setWifiUplink', params: ['action', 'device', 'ssid', 'key', 'encryption', 'bssid'], expect: {} });
var callMwanFixSubnet = rpc.declare({ object: 'doanduy.mwan', method: 'fixSubnet', params: ['new_lan_ip'], expect: {} });
var callAccessList    = rpc.declare({ object: 'doanduy.mwan', method: 'accessList', expect: {} });
var callAccessSet     = rpc.declare({ object: 'doanduy.mwan', method: 'accessSet', params: ['mac', 'name', 'mode', 'sched_start', 'sched_end', 'pin_wan'], expect: {} });
var callMwanDiagBundle = rpc.declare({ object: 'doanduy.mwan', method: 'diagBundle', expect: {} });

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
        var lastStats = {};
        var lastTs = 0;
        var currentWeights = {};
        var currentData = null;
        var scannedAps = [];

        var pane = E('div', { id: 'pane-mwan', style: 'display: none;' });

        var headerStatus = E('span', { style: 'font-size: 12.5px; font-weight: 700; padding: 4px 12px; border-radius: 999px; background: #e2e8f0; color: #334155;' }, [ txt('Đang tải...') ]);
        var lanAddrBadge = E('a', {
            href: '#',
            style: 'display: none; margin-left: 8px; font-size: 12px; font-weight: 800; padding: 4px 11px; border-radius: 999px; background: #eff6ff; color: #1d4ed8; border: 1px solid #bfdbfe; text-decoration: none;'
        }, [ txt('') ]);
        var toggleBtn = E('button', {
            class: 'btn',
            style: 'padding: 10px 22px; font-weight: 800; font-size: 14px; border-radius: 10px; border: none; cursor: pointer; background: #2563eb; color: #ffffff;'
        }, [ txt('⚡ Bật Gộp Băng Thông') ]);

        var collisionBanner = E('div', { style: 'display: none; margin-bottom: 16px; padding: 14px 16px; border-radius: 12px; background: #fef2f2; border: 1.5px solid #ef4444; color: #991b1b;' });
        var redirectBanner = E('div', { style: 'display: none; margin-bottom: 14px; padding: 12px 16px; border-radius: 12px; background: #dcfce7; border: 2px solid #059669; color: #064e3b; font-size: 13px; font-weight: 700;' });
        var shiftInfoBanner = E('div', { style: 'display: none; margin-bottom: 14px; padding: 11px 15px; border-radius: 12px; background: #ecfdf5; border: 1.5px solid #10b981; color: #065f46; font-size: 12.5px; font-weight: 700;' });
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
        var modeBar = E('div', { style: 'display: flex; gap: 10px; flex-wrap: wrap; margin-bottom: 16px;' });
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
        var inpGameWan = E('input', { type: 'text', class: 'cbi-input-text', style: 'width: 100%;', placeholder: 'Để trống = Tự chọn WAN ping thấp nhất' });
        var inpBankWan = E('input', { type: 'text', class: 'cbi-input-text', style: 'width: 100%;', placeholder: 'Để trống = WAN chính ổn định nhất' });
        var inpHoldSec = E('input', { type: 'number', min: '0', max: '300', class: 'cbi-input-text', style: 'width: 100%;', value: '20' });
        var inpGameHosts = E('input', { type: 'text', class: 'cbi-input-text', style: 'width: 100%;', placeholder: 'VD: 192.168.2.50 192.168.2.51' });
        var inpBankHosts = E('input', { type: 'text', class: 'cbi-input-text', style: 'width: 100%;', placeholder: 'VD: 192.168.2.60 (Ghim cứng 1 IP)' });

        function fieldBox(label, ctrl) {
            return E('div', {}, [
                E('label', { style: 'display: block; font-size: 12px; font-weight: 700; color: #475569; margin-bottom: 5px;' }, [ txt(label) ]),
                ctrl
            ]);
        }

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

        advWrap.appendChild(E('summary', { style: 'font-weight: 800; font-size: 14px; color: #1e293b; cursor: pointer;' }, [ txt('⚙️ Cấu Hình Nâng Cao (IPv6 Guard, Gaming Pin, Banking Pin & Nhật Ký)') ]));
        advWrap.appendChild(advBody);
        advWrap.appendChild(E('div', { style: 'display: flex; flex-wrap: wrap; align-items: center;' }, [ saveAdvBtn, copyDiagBtn ]));
        advWrap.appendChild(E('div', { style: 'margin-top: 14px; font-size: 12.5px; font-weight: 700; color: #475569;' }, [ txt('📜 Nhật ký hoạt động trực tiếp (/var/run/doanduy_mwan/mwan.log):') ]));
        advWrap.appendChild(logPre);

        var wifiStatusText = E('div', { style: 'font-size: 13px; color: #475569; margin-bottom: 10px;' }, [ txt('Chưa ghép sóng Wi-Fi/Mesh phụ.') ]);
        var wifiScanBtn = E('button', { class: 'btn', style: 'padding: 7px 14px; border-radius: 8px; border: 1.5px solid #2563eb; background: #eff6ff; color: #1d4ed8; font-weight: 700; cursor: pointer;' }, [ txt('📡 Quét Sóng Wi-Fi / Mesh') ]);
        var wifiDiscBtn = E('button', { class: 'btn', style: 'display: none; padding: 7px 14px; border-radius: 8px; border: 1.5px solid #dc2626; background: #fef2f2; color: #b91c1c; font-weight: 700; cursor: pointer; margin-left: 8px;' }, [ txt('✖ Ngắt Sóng Phụ') ]);
        var wifiApSelect = E('select', { class: 'cbi-input-select', style: 'min-width: 240px;' }, [
            E('option', { value: '' }, [ txt('-- Bấm Quét Sóng để chọn Wi-Fi/Mesh --') ])
        ]);
        var wifiPassInp = E('input', { type: 'password', class: 'cbi-input-text', placeholder: 'Mật khẩu Wi-Fi (bỏ trống nếu mở)', style: 'min-width: 200px;' });
        var wifiConnBtn = E('button', { class: 'btn', style: 'padding: 8px 16px; border-radius: 8px; border: none; background: #0284c7; color: #fff; font-weight: 700; cursor: pointer;' }, [ txt('🔗 Ghép Vào Gộp Băng Thông') ]);

        wifiCard.appendChild(E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px; margin-bottom: 10px;' }, [
            E('div', { style: 'font-weight: 800; font-size: 14.5px; color: #0f172a;' }, [ txt('📶 Gộp Thêm Sóng Wi-Fi / Mesh (Wireless WAN + 5G + Cáp Quang)') ]),
            E('div', {}, [wifiScanBtn, wifiDiscBtn])
        ]));
        wifiCard.appendChild(wifiStatusText);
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
            ui.showModal(_('Đang áp dụng'), [ E('p', { class: 'spinning' }, [ txt('Đang cập nhật chính sách Multi-WAN không gián đoạn...') ]) ]);
            callMwanSetConfig(
                mode,
                selIpv6.value,
                selMss.value,
                selAutoShift.value,
                inpGameWan.value.trim(),
                inpBankWan.value.trim(),
                String(inpHoldSec.value || '20'),
                inpGameHosts.value.trim(),
                inpBankHosts.value.trim(),
                buildWeightsStr()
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
            callMwanSetWifi('connect', ap.device, ap.ssid, wifiPassInp.value, ap.encryption || 'psk2', ap.bssid || '').then(function(res) {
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
            callMwanSetWifi('disconnect', '', '', '', '', '').then(function(res) {
                wifiDiscBtn.disabled = false;
                if (notifyRpc(res, 'Đã ngắt Wi-Fi Uplink!')) {
                    setTimeout(refreshStatus, 3000);
                }
            }).catch(function(e) {
                wifiDiscBtn.disabled = false;
                ui.addNotification(null, E('p', {}, [ txt('Lỗi ngắt Wi-Fi: ' + (e && e.message || e)) ]), 'danger');
            });
        });

        var advHydrated = false;
        function renderData(res) {
            if (!res || !res.success) return;
            currentData = res;
            var en = !!res.enabled;
            var st = res.status || {};
            var cfg = res.config || {};
            var sys = res.system || {};
            var wans = Array.isArray(st.wans) && st.wans.length ? st.wans : (Array.isArray(res.preview_wans) ? res.preview_wans : []);
            var isPreview = !(en && st.running) && !(Array.isArray(st.wans) && st.wans.length) && wans.length > 0;
            var nowMs = Date.now();
            var dtSec = lastTs > 0 ? (nowMs - lastTs) / 1000 : 0;

            var phaseTxt = (st.setup_phase === 'shifting_lan_ip') ? ' • Đang đổi IP LAN chống trùng...' : ((st.setup_phase === 'discovering_wans' || st.setup_phase === 'preparing_firewall_offload') ? ' • Đang tự cấu hình...' : '');
            setText(headerStatus, en && st.running
                ? ('🟢 ĐANG CHẠY v' + (st.version || '2.6.0') + ' • ' + (st.bal_wans || 0) + ' WAN Gộp / ' + (st.up_wans || 0) + ' WAN Sống' + phaseTxt)
                : (en ? '🟡 Đang khởi động...' : ('⚪ Đang Tắt' + (isPreview ? (' • Phát hiện ' + wans.length + ' WAN sẵn sàng gộp') : ' (An toàn mặc định)'))));
            headerStatus.style.background = (en && st.running) ? '#dcfce7' : '#f1f5f9';
            headerStatus.style.color = (en && st.running) ? '#166534' : '#475569';

            if (sys.lan_ip && /^\d+\.\d+\.\d+\.\d+$/.test(sys.lan_ip)) {
                lanAddrBadge.style.display = 'inline-block';
                lanAddrBadge.href = 'http://' + sys.lan_ip + '/cgi-bin/luci/admin/modem/control';
                setText(lanAddrBadge, '📍 Địa chỉ Router: http://' + sys.lan_ip);
            } else {
                lanAddrBadge.style.display = 'none';
            }

            setText(toggleBtn, en ? '⏹ Tắt Gộp Băng Thông' : '⚡ Bật Gộp Băng Thông');
            toggleBtn.style.background = en ? '#dc2626' : '#2563eb';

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

            // Mode quick buttons (send ONLY mode to avoid clobbering unedited fields!)
            clearEl(modeBar);
            [
                { k: 'balance',  t: '⚡ Cân Bằng Đa Luồng (1+1=2)', desc: 'Cộng dồn nhiều luồng + tự ghim Ngân hàng & Game' },
                { k: 'sticky',   t: '🔒 Cố Định IP Theo Thiết Bị',  desc: 'Mỗi máy 1 WAN cố định, nhiều máy chia đều WAN' },
                { k: 'failover', t: '🛡️ Chỉ Dự Phòng (Failover)',   desc: 'Chạy 1 WAN chính, tự chuyển nhanh khi đứt mạng' }
            ].forEach(function(m) {
                var act = (cfg.mode === m.k);
                modeBar.appendChild(E('button', {
                    class: 'btn',
                    style: 'flex: 1; min-width: 210px; text-align: left; padding: 11px 14px; border-radius: 12px; cursor: pointer; border: 2px solid ' + (act ? '#2563eb' : '#cbd5e1') + '; background: ' + (act ? '#eff6ff' : '#ffffff') + '; color: #0f172a;',
                    click: function() { saveModeOnly(m.k); }
                }, [
                    E('div', { style: 'font-weight: 800; font-size: 13.5px; color: ' + (act ? '#1d4ed8' : '#0f172a') + ';' }, [ txt(m.t) ]),
                    E('div', { style: 'font-size: 11.5px; color: #64748b; margin-top: 3px;' }, [ txt(m.desc) ])
                ]));
            });

            var totRxMbps = 0, totTxMbps = 0;
            clearEl(wanGrid);
            wans.forEach(function(w) {
                var prev = lastStats[w.iface];
                var rxMbps = prev ? parseFloat(fmtMbps((parseFloat(w.rx_bytes || 0) - prev.rx), dtSec)) : 0;
                var txMbps = prev ? parseFloat(fmtMbps((parseFloat(w.tx_bytes || 0) - prev.tx), dtSec)) : 0;
                if (rxMbps < 0) rxMbps = 0;
                if (txMbps < 0) txMbps = 0;
                totRxMbps += rxMbps;
                totTxMbps += txMbps;
                lastStats[w.iface] = { rx: parseFloat(w.rx_bytes || 0), tx: parseFloat(w.tx_bytes || 0) };
                if (currentWeights[w.iface] === undefined) currentWeights[w.iface] = w.weight || 1;

                var isReady = (w.state === 'READY');
                var isUp = (w.state === 'UP' && w.ubus_up === 1);
                var isStandby = isUp && w.dup_standby === 1;
                var badgeText = isReady ? '🔵 SẴN SÀNG GỘP' : (!isUp ? '🔴 MẤT MẠNG' : (isStandby ? '🟡 DỰ PHÒNG (TRÙNG IP)' : '🟢 ĐANG GỘP'));
                var borderCol = isReady ? '#3b82f6' : (!isUp ? '#ef4444' : (isStandby ? '#f59e0b' : '#10b981'));
                var bgBadge = isReady ? '#dbeafe' : (!isUp ? '#fee2e2' : (isStandby ? '#fef3c7' : '#dcfce7'));
                var colBadge = isReady ? '#1e40af' : (!isUp ? '#991b1b' : (isStandby ? '#92400e' : '#166534'));

                var wtSel = E('select', {
                    style: 'padding: 3px 6px; border-radius: 6px; border: 1px solid #cbd5e1; font-weight: 700;',
                    change: function(ev) {
                        currentWeights[w.iface] = parseInt(ev.target.value, 10) || 1;
                        callMwanSetWeights(buildWeightsStr()).then(function(r) {
                            notifyRpc(r, 'Đã cập nhật trọng số WAN ' + w.iface + '!');
                        }).catch(function() {});
                    }
                });
                for (var wi = 1; wi <= 10; wi++) {
                    var opt = E('option', { value: String(wi) }, [ txt('Trọng số x' + wi) ]);
                    if (wi === currentWeights[w.iface]) opt.selected = true;
                    wtSel.appendChild(opt);
                }

                wanGrid.appendChild(E('div', {
                    style: 'background: #ffffff; border: 2px solid ' + borderCol + '; border-radius: 14px; padding: 14px 16px; box-shadow: 0 4px 14px rgba(15,23,42,0.05);'
                }, [
                    E('div', { style: 'display: flex; justify-content: space-between; align-items: center; margin-bottom: 8px;' }, [
                        E('div', { style: 'font-weight: 850; font-size: 15px; color: #0f172a;' }, [ txt('WAN #' + w.id + ' • ' + w.iface + ' (' + w.dev + ')') ]),
                        E('span', { style: 'font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: ' + bgBadge + '; color: ' + colBadge + ';' }, [ txt(badgeText) ])
                    ]),
                    E('div', { style: 'font-size: 12.5px; color: #334155; line-height: 1.7;' }, [
                        E('div', {}, [ txt('🌐 Public IP: ' + (w.pub_ip || 'Đang dò...') + '  |  IP/GW: ' + (w.ip || '-') + ' → ' + (w.gw || '-')) ]),
                        E('div', {}, [ txt('⏱ Ping: ' + (w.rtt_ms || '-') + ' ms  |  Sức khỏe: ' + (w.probe_score || 0) + '/3  |  Mark: ' + (w.mark || '-')) ]),
                        E('div', { style: 'font-weight: 700; color: #0369a1; margin-top: 4px;' }, [ txt('⬇️ ' + rxMbps.toFixed(1) + ' Mbps  •  ⬆️ ' + txMbps.toFixed(1) + ' Mbps  (Dữ liệu: ⬇️' + fmtBytes(w.rx_bytes) + ' / ⬆️' + fmtBytes(w.tx_bytes) + ')') ])
                    ]),
                    E('div', { style: 'display: flex; justify-content: space-between; align-items: center; margin-top: 10px; padding-top: 8px; border-top: 1px dashed #e2e8f0;' }, [
                        E('span', { style: 'font-size: 11.5px; color: #64748b;' }, [ txt('Tỷ lệ chia luồng:') ]),
                        wtSel
                    ])
                ]));
            });
            lastTs = nowMs;

            if (!wans.length) {
                wanGrid.appendChild(E('div', { style: 'padding: 16px; color: #64748b; background: #f8fafc; border-radius: 12px;' }, [ txt('Chưa phát hiện WAN nào đang hoạt động. Bật Gộp Băng Thông sau khi cắm dây WAN, SIM 5G hoặc ghép sóng Wi-Fi phía dưới.') ]));
            }

            clearEl(summaryRow);
            var prevWansSig = knownWanIfaces.join(',');
            knownWanIfaces = wans.map(function(x) { return x.iface; }).filter(Boolean);
            if (lastAccessRes && knownWanIfaces.join(',') !== prevWansSig) renderAccessDevices(lastAccessRes);
            [
                { k: 'Tổng Tải Xuống', v: totRxMbps.toFixed(1) + ' Mbps', c: '#0284c7' },
                { k: 'Tổng Tải Lên', v: totTxMbps.toFixed(1) + ' Mbps', c: '#7c3aed' },
                { k: 'WAN Ngân Hàng / Game', v: 'Slot #' + (st.bank_wan_slot || '-') + ' / #' + (st.game_wan_slot || '-'), c: '#0f766e' },
                { k: 'Hardware Offload', v: sys.flow_hw ? '🚀 HW + SW Bật' : (sys.flow_sw ? '⚡ SW Bật' : '🛡️ Tắt (CPU)'), c: '#334155' }
            ].forEach(function(tile) {
                summaryRow.appendChild(E('div', { style: 'background: #ffffff; border: 1.5px solid #e2e8f0; border-radius: 12px; padding: 12px 14px;' }, [
                    E('div', { style: 'font-size: 11.5px; font-weight: 700; color: #64748b;' }, [ txt(tile.k) ]),
                    E('div', { style: 'font-size: 17px; font-weight: 850; color: ' + tile.c + '; margin-top: 3px;' }, [ txt(tile.v) ])
                ]));
            });

            if (sys.wifi_uplink_ssid) {
                setText(wifiStatusText, '✅ Đang ghép sóng phụ: ' + sys.wifi_uplink_ssid + ' (' + (sys.wifi_uplink_device || '') + ')' + (sys.wed_enable === 'Y' ? ' — ⚠️ WED=Y trên mt7915e, cần tắt wed_enable=N để STA RX hoạt động!' : ''));
                wifiDiscBtn.style.display = 'inline-block';
            } else {
                setText(wifiStatusText, 'Chưa ghép sóng Wi-Fi/Mesh phụ. Bấm Quét Sóng để thêm 1 đường mạng không dây gộp cùng 5G / Cáp quang.');
                wifiDiscBtn.style.display = 'none';
            }

            if (!advHydrated) {
                advHydrated = true;
                selIpv6.value = cfg.ipv6_mode || 'block_leak';
                selMss.value = cfg.mss_clamp === false ? '0' : '1';
                selAutoShift.value = cfg.auto_lan_shift === false ? '0' : '1';
                inpGameWan.value = cfg.game_wan || '';
                inpBankWan.value = cfg.bank_wan || '';
                inpHoldSec.value = String(cfg.banking_hold_sec != null ? cfg.banking_hold_sec : 20);
                inpGameHosts.value = cfg.game_hosts || '';
                inpBankHosts.value = cfg.banking_hosts || '';
            }

            setText(logPre, (Array.isArray(res.logs) && res.logs.length) ? res.logs.join('\n') : 'Chưa có nhật ký.');
        }

        function refreshStatus() {
            if (polling) return;
            polling = true;
            callMwanStatus().then(function(res) {
                polling = false;
                renderData(res);
            }).catch(function() {
                polling = false;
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

                var policyNote = (d.policy_blocked && !isBlk) ? ' [Chính sách: Chờ mở/lịch]' : (d.mode === 'schedule' ? (' [Lịch ' + (d.sched_start || '22:30') + '→' + (d.sched_end || '06:30') + ']') : '');
                accessListWrap.appendChild(E('div', {
                    style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px; padding: 10px 12px; margin-bottom: 8px; border-radius: 10px; background: ' + rowBg + '; border: 1.5px solid ' + rowBd + ';'
                }, [
                    E('div', { style: 'min-width: 190px;' }, [
                        E('div', { style: 'font-weight: 800; font-size: 13px; color: #0f172a;' }, [ txt((d.online ? '🟢 ' : '⚪ ') + (d.name || d.mac) + (isBlk ? ' [ĐANG CHẶN]' : policyNote)) ]),
                        E('div', { style: 'font-size: 11.5px; color: #475569;' }, [ txt('IP: ' + (d.ip || '-') + '  •  MAC: ' + d.mac + (isBlk && d.nft_active ? '  •  nftables chặn cứng' : '')) ])
                    ]),
                    E('div', { style: 'display: flex; flex-wrap: wrap; gap: 6px; align-items: center;' }, [
                        modeSel, schedBox, pinSel, saveBtn, quickBtn
                    ])
                ]));
            });
        }

        function refreshAccessList() {
            callAccessList().then(renderAccessDevices).catch(function() {});
        }

        pane.appendChild(E('div', {
            style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 12px; background: #ffffff; border: 1.5px solid #cbd5e1; border-radius: 14px; padding: 16px 18px; margin-bottom: 16px;'
        }, [
            E('div', {}, [
                E('div', { style: 'font-size: 17px; font-weight: 850; color: #0f172a;' }, [ txt('🚀 Gộp Băng Thông Tự Động (Multi-WAN 1+1=2 & Auto-Failover)') ]),
                E('div', { style: 'margin-top: 6px; display: flex; flex-wrap: wrap; align-items: center; gap: 6px;' }, [headerStatus, lanAddrBadge])
            ]),
            toggleBtn
        ]));
        pane.appendChild(redirectBanner);
        pane.appendChild(shiftInfoBanner);
        pane.appendChild(linkWarnBanner);
        pane.appendChild(collisionBanner);
        pane.appendChild(modeBar);
        pane.appendChild(summaryRow);
        pane.appendChild(wanGrid);
        pane.appendChild(wifiCard);
        pane.appendChild(accessCard);
        pane.appendChild(advWrap);

        pane._onShow = function() {
            refreshStatus();
            refreshAccessList();
            if (!pollTimer) {
                pollTimer = setInterval(function() {
                    if (pane.style.display !== 'none') refreshStatus();
                }, 4000);
            }
        };

        return pane;
    }
});
