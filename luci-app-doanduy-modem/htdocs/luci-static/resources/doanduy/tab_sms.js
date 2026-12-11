// [VERIFIED-GOLDEN: luci-mod-tab-sms-v250 | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
// Scenario 02 (SIM & SMS) — LuCI Tab 1: Quản Lý SIM, Lịch Gia Hạn Tự Động & Hộp Thư SMS (Router ME & SIM SM)
'use strict';
'require baseclass';
'require rpc';
'require ui';

var callFetchSMS         = rpc.declare({ object: 'luci.sms-status', method: 'fetchSMSNow', expect: { } });
var callDeleteAllSMS     = rpc.declare({ object: 'luci.sms-status', method: 'deleteAllSMS', params: ['modem_id', 'iccid', 'backend', 'imei', 'transport_gen', 'iserial'], expect: { } });
var callDeleteSingleSMS  = rpc.declare({ object: 'luci.sms-status', method: 'deleteSingleSMS', params: ['indices', 'storage', 'modem_id', 'iccid', 'fingerprint', 'backend'], expect: { } });
var callSendSMS          = rpc.declare({ object: 'luci.sms-status', method: 'sendSMS', params: ['target', 'msg'] });
var callCheckDataBalance = rpc.declare({ object: 'luci.sms-status', method: 'checkDataBalance', expect: { } });
var callSetSmsTgMirror   = rpc.declare({ object: 'luci.sms-status', method: 'setSmsTgMirror', params: ['enabled'], expect: { } });
var callGetSimLockState  = rpc.declare({ object: 'luci.sms-status', method: 'getSimLockState', params: ['iface'], expect: { } });
var callUnlockSimPinPuk  = rpc.declare({ object: 'luci.sms-status', method: 'unlockSimPinPuk', params: ['pin', 'puk', 'iface'], expect: { } });
var callSimGetState      = rpc.declare({ object: 'doanduy.sim', method: 'getState', expect: { } });
var callSimSaveTime      = rpc.declare({ object: 'doanduy.sim', method: 'saveTime', params: ['time'], expect: { } });
var callSimSavePackage   = rpc.declare({ object: 'doanduy.sim', method: 'savePackage', params: ['package', 'dest'], expect: { } });
var callSimSetAutoRoll   = rpc.declare({ object: 'doanduy.sim', method: 'setAutoRoll', params: ['enabled'], expect: { } });
var callSimRollNextTime  = rpc.declare({ object: 'doanduy.sim', method: 'rollNextTime', expect: { } });
var callSimTestSendNow   = rpc.declare({ object: 'doanduy.sim', method: 'testSendNow', params: ['force_override', 'roll_after', 'expected_package', 'expected_dest', 'expected_rev', 'expected_iccid'], expect: { } });
var callGetRfStatus      = rpc.declare({ object: 'doanduy.rf', method: 'getStatus', expect: { } });
var callChangeIMEI       = rpc.declare({ object: 'doanduy.rf', method: 'changeIMEI', params: ['imei', 'brand', 'expected_card_id'] });

function parseAndRenderSMS(rawOrStructured, modemId, onInboxRefresh) {
    var finalSMSList = [];
    var snapModemId = '';
    var snapIccid = '';
    var snapBackend = '';
    var isStructured = (rawOrStructured && typeof rawOrStructured === 'object' && rawOrStructured.version === 2 && Array.isArray(rawOrStructured.messages));

    if (isStructured) {
        snapModemId = (typeof rawOrStructured.modem_id === 'string') ? rawOrStructured.modem_id : '';
        snapIccid = (typeof rawOrStructured.iccid === 'string') ? rawOrStructured.iccid : '';
        snapBackend = (typeof rawOrStructured.backend === 'string') ? rawOrStructured.backend : 'at';
        if (rawOrStructured.messages.length === 0) {
            return [ E('div', { style: 'padding: 24px; text-align: center; color: #475569; font-size: 14px; background: #f8fafc; border-radius: 10px; border: 1px dashed #cbd5e1;' }, '📭 Hộp thư trống hoặc chưa có tin nhắn mới.') ];
        }
        var snapPort = (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.getInboxPort === 'function') ? onInboxRefresh.getInboxPort() : '';
        rawOrStructured.messages.forEach(function(m) {
            if (!m || typeof m !== 'object') return;
            var stCode = (m.store === 'SM' || m.store === 'ME' || m.store === 'MT') ? m.store : 'UNKNOWN';
            var rawIds = String(m.indices || '').split(',').map(function(x) { return x.trim(); }).filter(function(x) { return /^[0-9]+$/.test(x); });
            var partSlots = Array.isArray(m.part_slots) ? m.part_slots : [];
            if (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.isDeleted === 'function') {
                if (m.loose_multipart === true && partSlots.length > 0) {
                    partSlots = partSlots.filter(function(ps) {
                        var pid = ps && String(ps.id || '');
                        return pid ? !onInboxRefresh.isDeleted(stCode, [pid], snapPort, snapIccid, String(ps.fingerprint || m.fingerprint || '')) : true;
                    });
                    if (partSlots.length === 0) return;
                } else if (rawIds.length > 0 && onInboxRefresh.isDeleted(stCode, rawIds, snapPort, snapIccid, String(m.fingerprint || ''))) {
                    return;
                }
            }
            finalSMSList.push({
                from: String(m.from || 'Không xác định'),
                storage: stCode === 'SM' ? 'Thẻ SIM (SM)' : (stCode === 'ME' ? 'Router (ME)' : (stCode === 'MT' ? 'Kho tổng hợp (MT)' : 'Không rõ kho')),
                storageCode: stCode,
                datetime: String(m.datetime || ''),
                ts: Number(m.utc_epoch) || 0,
                rawIds: rawIds,
                fullBody: String(m.body || '').replace(/\\n/g, '\n').replace(/\\r/g, '').trim(),
                fingerprint: String(m.fingerprint || ''),
                looseMultipart: m.loose_multipart === true && partSlots.length > 1,
                partSlots: partSlots,
                backend: String(m.backend || snapBackend || 'at'),
                modemId: snapModemId,
                iccid: snapIccid
            });
        });
    } else {
        var rawText = rawOrStructured;
        if (!rawText || typeof rawText !== 'string' || (!rawText.match(/MSG:\s*[0-9]+/i) && !rawText.match(/Tin nhắn\s*#[0-9]+/i))) {
            return [ E('div', { style: 'padding: 24px; text-align: center; color: #475569; font-size: 14px; background: #f8fafc; border-radius: 10px; border: 1px dashed #cbd5e1;' }, '📭 Hộp thư trống hoặc chưa có tin nhắn mới.') ];
        }
        // Legacy text fallback is STRICTLY read-only (no display-text guessing for delete target!)
        var lines = rawText.split('\n'), rawMessages = [], curMsg = null;
        for (var i = 0; i < lines.length; i++) {
            var line = lines[i], trimmed = line.trim();
            if (/^\[.*\]$/.test(trimmed)) {
                var pcieMatch = trimmed.match(/^\[\s*Tin nhắn\s*#([0-9]+)\s*từ\s*([^(\]]+)\s*\(([^)]*)\)\s*\]/i);
                if (pcieMatch) {
                    if (curMsg) rawMessages.push(curMsg);
                    curMsg = { id: pcieMatch[1].trim(), from: pcieMatch[2].trim(), datetime: pcieMatch[3].trim(), contentLines: [] };
                }
                continue;
            }
            if (trimmed.match(/^MSG:\s*[0-9]+/i)) {
                if (curMsg) rawMessages.push(curMsg);
                curMsg = { id: trimmed.replace(/^MSG:\s*/i, '').trim(), from: 'Không xác định', datetime: '', contentLines: [] };
                continue;
            }
            if (!curMsg) continue;
            if (trimmed.match(/^From:\s*/i)) curMsg.from = trimmed.replace(/^From:\s*/i, '').trim();
            else if (trimmed.match(/^Date\/Time:\s*/i)) curMsg.datetime = trimmed.replace(/^Date\/Time:\s*/i, '').trim();
            else if (!trimmed.match(/^Reference number:\s*/i) && !trimmed.match(/^SMS segment\s*[0-9]+/i)) {
                curMsg.contentLines.push(line);
            }
        }
        if (curMsg) rawMessages.push(curMsg);
        rawMessages.forEach(function(m) {
            var cleanText = m.contentLines.join(' ').replace(/\s+/g, ' ').replace(/\\n/g, '\n').replace(/\\r/g, '').trim();
            if (cleanText) {
                finalSMSList.push({
                    from: m.from,
                    storage: 'Cache cũ (chỉ đọc)',
                    storageCode: 'UNKNOWN',
                    datetime: m.datetime,
                    ts: parseInt(m.id, 10) || 0,
                    rawIds: [m.id],
                    fullBody: cleanText,
                    fingerprint: '',
                    backend: '',
                    modemId: '',
                    iccid: ''
                });
            }
        });
    }

    finalSMSList.sort(function(a, b) { return b.ts - a.ts; });

    if (finalSMSList.length === 0) {
        return [ E('div', { style: 'padding: 24px; text-align: center; color: #475569; font-size: 14px; background: #f8fafc; border-radius: 10px; border: 1px dashed #cbd5e1;' }, '📭 Hộp thư trống hoặc chưa có tin nhắn mới.') ];
    }

    var copyTextWithFeedback = function(textToCopy, toastText) {
        var msg = toastText || '📋 Đã sao chép nội dung tin nhắn!';
        var copyFallback = function() {
            var ta = document.createElement('textarea');
            ta.value = textToCopy;
            document.body.appendChild(ta);
            ta.select();
            document.execCommand('copy');
            document.body.removeChild(ta);
            ui.addNotification(null, E('p', msg), 'info');
        };
        if (navigator && navigator.clipboard && navigator.clipboard.writeText) {
            navigator.clipboard.writeText(textToCopy).then(function() {
                ui.addNotification(null, E('p', msg), 'info');
            }).catch(copyFallback);
        } else {
            copyFallback();
        }
    };

    var cards = [];
    finalSMSList.forEach(function(item) {
        var stCode = item.storageCode || 'UNKNOWN';
        var isSim = (stCode === 'SM');
        var isMe = (stCode === 'ME');
        var isMt = (stCode === 'MT');
        var canDeleteSingle = (isSim || isMe) && Boolean(item.modemId) && Boolean(item.fingerprint) && item.rawIds.length > 0;
        var badgeColor = isSim ? '#2563eb' : (isMe ? '#d97706' : (isMt ? '#7c3aed' : '#475569'));
        var badgeBg = isSim ? '#eff6ff' : (isMe ? '#fffbeb' : (isMt ? '#f5f3ff' : '#f1f5f9'));
        var badgeBorder = isSim ? '#bfdbfe' : (isMe ? '#fde68a' : (isMt ? '#ddd6fe' : '#cbd5e1'));
        var badgeIcon = isSim ? '📱' : (isMe ? '💾' : (isMt ? '📦' : '📄'));
        var badgeText = isSim ? 'Thẻ SIM (SM)' : (isMe ? 'Router (ME)' : (isMt ? 'Kho tổng hợp (MT)' : (item.storage || 'Chỉ đọc')));

        var isLooseMulti = Boolean(item.looseMultipart && item.partSlots && item.partSlots.length > 1);
        var bodyContentNode;
        var deleteBtnNode;
        var row = null;
        if (isLooseMulti) {
            var segNodes = item.partSlots.map(function(ps) {
                var sid = String(ps.id || '');
                var sfp = String(ps.fingerprint || '');
                var sbody = String(ps.body || '').replace(/\\n/g, '\n').replace(/\\r/g, '').trim();
                var canDelPart = (isSim || isMe) && Boolean(item.modemId) && Boolean(sid) && Boolean(sfp);
                var segNode = null;
                var partCopyBtn = E('button', {
                    class: 'btn cbi-button',
                    title: 'Sao chép riêng nội dung gốc của phần này',
                    style: 'font-size: 11px; padding: 2px 8px; font-weight: 700; border-radius: 6px; background: #f1f5f9; color: #334155; border: 1px solid #cbd5e1; cursor: pointer;',
                    click: function() {
                        copyTextWithFeedback(sbody, '📋 Đã sao chép phần #' + (ps.part || sid) + ' (ô #' + (sid || '?') + ')!');
                    }
                }, '📋 Sao chép phần #' + (ps.part || ps.id));
                var partDelBtn = canDelPart
                    ? E('button', {
                        class: 'btn cbi-button cbi-button-remove',
                        title: 'Xóa riêng ô lưu này sau khi xác minh ICCID & dấu vân tay',
                        style: 'font-size: 11px; padding: 2px 8px; font-weight: 700; border-radius: 6px;',
                        click: function(ev) {
                            if (!confirm('Xóa riêng phần #' + (ps.part || sid) + ' (ô ' + sid + ' / ' + stCode + ')?')) return;
                            var btn = ev.currentTarget || ev.target;
                            if (btn) btn.disabled = true;
                            var snapPort = (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.getInboxPort === 'function') ? onInboxRefresh.getInboxPort() : '';
                            var snapAtClick = (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.getSnapshotGen === 'function') ? onInboxRefresh.getSnapshotGen() : null;
                            if (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.beginSingleDelete === 'function') onInboxRefresh.beginSingleDelete(snapAtClick);
                            callDeleteSingleSMS(sid, stCode, item.modemId, item.iccid || '', sfp, item.backend || 'at').then(function(res) {
                                var delState = (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.endSingleDelete === 'function') ? onInboxRefresh.endSingleDelete(snapAtClick, Boolean(res && res.success === true)) : { active: 0, dirty: Boolean(res && res.success === true), globalActive: 0, sameSnapshot: true };
                                var sameSnap = (snapAtClick === null || typeof onInboxRefresh.getSnapshotGen !== 'function' || snapAtClick === onInboxRefresh.getSnapshotGen());
                                if (!res || res.success !== true) {
                                    if (sameSnap && btn) btn.disabled = false;
                                    if (sameSnap) ui.addNotification(null, E('p', ['❌ ' + ((res && res.message) || 'Xóa phần tin thất bại!')]), 'error');
                                    if (delState.dirty && delState.active === 0 && typeof onInboxRefresh.hasNonDeleteInFlight === 'function' && !onInboxRefresh.hasNonDeleteInFlight()) {
                                        if (typeof onInboxRefresh.triggerPostDeleteRefresh === 'function') onInboxRefresh.triggerPostDeleteRefresh();
                                    }
                                    return;
                                }
                                var curMid = (typeof onInboxRefresh.getInboxModemId === 'function') ? onInboxRefresh.getInboxModemId() : item.modemId;
                                var curIccid = (typeof onInboxRefresh.getInboxIccid === 'function') ? onInboxRefresh.getInboxIccid() : (item.iccid || '');
                                var sameIdentity = sameSnap || (curMid === item.modemId && (!curIccid || !item.iccid || curIccid === item.iccid));
                                if (sameIdentity && typeof onInboxRefresh === 'function' && typeof onInboxRefresh.markDeleted === 'function') onInboxRefresh.markDeleted(stCode, [sid], snapPort);
                                if (sameSnap) {
                                    if (segNode && segNode.remove) segNode.remove();
                                    var remSegs = bodyContentNode && bodyContentNode.querySelectorAll ? bodyContentNode.querySelectorAll('[data-loose-seg="1"]') : null;
                                    if (remSegs && remSegs.length === 0 && row && row.remove) row.remove();
                                    if (delState.active > 0 || !delState.dirty) return;
                                } else {
                                    var curBox = document.getElementById('modem-ctrl-sms-inbox');
                                    if (sameIdentity && curBox && curBox.querySelectorAll) {
                                        var segTargetKey = stCode + '|' + sid;
                                        Array.prototype.forEach.call(curBox.querySelectorAll('[data-loose-seg="1"]'), function(el) {
                                            var elRow = el.closest ? el.closest('[data-sms-row-key]') : null;
                                            var elIccid = el.getAttribute('data-sms-iccid') || (elRow && elRow.getAttribute('data-sms-iccid')) || '';
                                            if (el.getAttribute('data-sms-seg-key') === segTargetKey && el.getAttribute('data-sms-modem') === (item.modemId || '') && elIccid === (item.iccid || '')) {
                                                if (el.remove) el.remove();
                                                if (elRow && elRow.querySelectorAll && elRow.querySelectorAll('[data-loose-seg="1"]').length === 0 && elRow.remove) elRow.remove();
                                            }
                                        });
                                    }
                                    if (!sameIdentity || delState.globalActive > 0) {
                                        if (sameIdentity && typeof onInboxRefresh.markPendingRefreshAfterScan === 'function') onInboxRefresh.markPendingRefreshAfterScan();
                                        return;
                                    }
                                }
                                if (typeof onInboxRefresh.hasNonDeleteInFlight === 'function' && onInboxRefresh.hasNonDeleteInFlight()) {
                                    if (typeof onInboxRefresh.markPendingRefreshAfterScan === 'function') onInboxRefresh.markPendingRefreshAfterScan();
                                    return;
                                }
                                var box = document.getElementById('modem-ctrl-sms-inbox');
                                if (box) {
                                    var reqGen = (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.beginRequest === 'function') ? onInboxRefresh.beginRequest(true) : null;
                                    var fetchCommitSeq = (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.getDeleteCommitSeq === 'function') ? onInboxRefresh.getDeleteCommitSeq() : null;
                                    callFetchSMS().then(function(rep) {
                                        if (reqGen !== null && typeof onInboxRefresh.isRequestCurrent === 'function' && !onInboxRefresh.isRequestCurrent(reqGen)) return;
                                        if (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.hasSingleDeleteInFlight === 'function' && onInboxRefresh.hasSingleDeleteInFlight(snapAtClick)) return;
                                        if (!rep || rep.success !== true) {
                                            ui.addNotification(null, E('p', ['⚠️ Đã xóa ô #' + sid + ', nhưng không làm mới được hộp thư (' + ((rep && rep.message) || 'modem bận') + ') — giữ nguyên danh sách hiện tại!']), 'warning');
                                            return;
                                        }
                                        var nextMid = (typeof rep.modem_id === 'string') ? rep.modem_id : '';
                                        var nextData = (rep.inbox_data && rep.inbox_data.version === 2) ? rep.inbox_data : (rep.inbox || '');
                                        if (typeof onInboxRefresh === 'function') onInboxRefresh(nextData, nextMid, null, rep, fetchCommitSeq);
                                        var renderMid = (typeof onInboxRefresh.getInboxModemId === 'function') ? onInboxRefresh.getInboxModemId() : nextMid;
                                        box.innerHTML = '';
                                        parseAndRenderSMS(nextData, renderMid, onInboxRefresh).forEach(function(n) { box.appendChild(n); });
                                    }).catch(function() {
                                        if (reqGen !== null && typeof onInboxRefresh.isRequestCurrent === 'function' && !onInboxRefresh.isRequestCurrent(reqGen)) return;
                                        ui.addNotification(null, E('p', ['⚠️ Đã xóa ô #' + sid + ', nhưng lỗi làm mới hộp thư — giữ nguyên danh sách hiện tại!']), 'warning');
                                    });
                                }
                            }).catch(function(err) {
                                var delState = (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.endSingleDelete === 'function') ? onInboxRefresh.endSingleDelete(snapAtClick, false) : { active: 0, dirty: false, globalActive: 0 };
                                var sameSnap = (snapAtClick === null || typeof onInboxRefresh.getSnapshotGen !== 'function' || snapAtClick === onInboxRefresh.getSnapshotGen());
                                if (sameSnap) {
                                    if (btn) btn.disabled = false;
                                    ui.addNotification(null, E('p', ['❌ Lỗi xóa tin nhắn: ' + err]), 'error');
                                }
                                if (delState.dirty && delState.active === 0 && typeof onInboxRefresh.hasNonDeleteInFlight === 'function' && !onInboxRefresh.hasNonDeleteInFlight()) {
                                    if (typeof onInboxRefresh.triggerPostDeleteRefresh === 'function') onInboxRefresh.triggerPostDeleteRefresh();
                                }
                            });
                        }
                    }, '🗑️ Xóa phần #' + (ps.part || ps.id))
                    : E('button', {
                        class: 'btn cbi-button',
                        disabled: true,
                        style: 'font-size: 11px; padding: 2px 8px; font-weight: 700; border-radius: 6px; opacity: 0.55; cursor: not-allowed;'
                    }, '🔒 Không xóa lẻ');
                segNode = E('div', {
                    'data-loose-seg': '1',
                    'data-sms-seg-key': stCode + '|' + sid,
                    'data-sms-modem': item.modemId || '',
                    'data-sms-iccid': item.iccid || '',
                    'data-sms-fp': String(ps.fingerprint || item.fingerprint || ''),
                    style: 'background: #ffffff; border: 1px solid #e2e8f0; border-radius: 6px; padding: 8px 10px; display: flex; flex-direction: column; gap: 6px;'
                }, [
                    E('div', { style: 'display: flex; justify-content: space-between; align-items: center; gap: 8px; flex-wrap: wrap;' }, [
                        E('span', { style: 'font-size: 11.5px; font-weight: 750; color: #334155;' }, [
                            '🧩 Phần #' + (ps.part || '?') + ' • Ô lưu #' + (sid || '?') + ' (' + stCode + ')' + (ps.datetime ? (' • ' + ps.datetime) : '')
                        ]),
                        E('div', { style: 'display: flex; align-items: center; gap: 6px;' }, [
                            partCopyBtn,
                            partDelBtn
                        ])
                    ]),
                    E('div', {
                        style: 'font-size: 13px; color: #1e293b; line-height: 1.55; white-space: pre-wrap; word-break: break-word; font-weight: 550;'
                    }, [sbody || '(Không có nội dung phần này)'])
                ]);
                return segNode;
            });
            bodyContentNode = E('div', {
                style: 'display: flex; flex-direction: column; gap: 8px; background: #fffbeb; padding: 10px 12px; border-radius: 6px; border: 1px solid #fde68a;'
            }, [
                E('div', { style: 'font-size: 11.5px; font-weight: 750; color: #92400e;' }, [
                    '⚠️ Nhóm nhiều phần dự đoán (chưa xác thực — có thể trùng mã tham chiếu UDH giữa hai tin khác nhau). Hiển thị từng đoạn gốc và nút sao chép/xóa theo từng ô lưu:'
                ])
            ].concat(segNodes));
            deleteBtnNode = E('span', {
                style: 'font-size: 11px; color: #92400e; font-weight: 700; align-self: center;'
            }, '🔒 Xóa riêng từng phần ở trên');
        } else {
            bodyContentNode = E('div', {
                style: 'font-size: 13.5px; color: #1e293b; line-height: 1.6; white-space: pre-wrap; word-break: break-word; background: #f8fafc; padding: 12px 14px; border-radius: 6px; border: 1px solid #f1f5f9; font-weight: 550;'
            }, [item.fullBody || '(Không có nội dung)']);
            deleteBtnNode = canDeleteSingle
            ? E('button', {
                class: 'btn cbi-button cbi-button-remove',
                style: 'font-size: 11.5px; padding: 3px 10px; font-weight: 700; border-radius: 6px;',
                click: function(ev) {
                    var idStr = item.rawIds.join(',');
                    var storeCode = stCode;
                    if (!confirm('Xóa tin nhắn này (' + idStr + ' / ' + storeCode + ')?')) return;
                    var btn = ev.currentTarget || ev.target;
                    if (btn) btn.disabled = true;
                    var snapPort = (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.getInboxPort === 'function') ? onInboxRefresh.getInboxPort() : '';
                    var snapAtClick = (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.getSnapshotGen === 'function') ? onInboxRefresh.getSnapshotGen() : null;
                    if (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.beginSingleDelete === 'function') onInboxRefresh.beginSingleDelete(snapAtClick);
                    callDeleteSingleSMS(idStr, storeCode, item.modemId, item.iccid || '', item.fingerprint, item.backend || 'at').then(function(res) {
                        var delState = (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.endSingleDelete === 'function') ? onInboxRefresh.endSingleDelete(snapAtClick, Boolean(res && res.success === true)) : { active: 0, dirty: Boolean(res && res.success === true), globalActive: 0 };
                        var sameSnap = (snapAtClick === null || typeof onInboxRefresh.getSnapshotGen !== 'function' || snapAtClick === onInboxRefresh.getSnapshotGen());
                        if (!res || res.success !== true) {
                            if (sameSnap && btn) btn.disabled = false;
                            if (sameSnap) ui.addNotification(null, E('p', ['❌ ' + ((res && res.message) || 'Xóa tin nhắn thất bại!')]), 'error');
                            if (delState.dirty && delState.active === 0 && typeof onInboxRefresh.hasNonDeleteInFlight === 'function' && !onInboxRefresh.hasNonDeleteInFlight()) {
                                if (typeof onInboxRefresh.triggerPostDeleteRefresh === 'function') onInboxRefresh.triggerPostDeleteRefresh();
                            }
                            return;
                        }
                        var curMid = (typeof onInboxRefresh.getInboxModemId === 'function') ? onInboxRefresh.getInboxModemId() : item.modemId;
                        var curIccid = (typeof onInboxRefresh.getInboxIccid === 'function') ? onInboxRefresh.getInboxIccid() : (item.iccid || '');
                        var sameIdentity = sameSnap || (curMid === item.modemId && curIccid === (item.iccid || ''));
                        if (sameIdentity && typeof onInboxRefresh === 'function' && typeof onInboxRefresh.markDeleted === 'function') onInboxRefresh.markDeleted(storeCode, item.rawIds, snapPort, item.iccid || '', item.fingerprint || '');
                        if (sameSnap) {
                            if (row && row.remove) row.remove();
                            if (delState.active > 0 || !delState.dirty) return;
                        } else {
                            var curBox = document.getElementById('modem-ctrl-sms-inbox');
                            if (sameIdentity && curBox && curBox.querySelectorAll) {
                                var rowTargetKey = storeCode + '|' + item.rawIds.join(',');
                                var delIdMap = {};
                                item.rawIds.forEach(function(id) { var sid = String(id || '').trim(); if (sid) delIdMap[sid] = true; });
                                Array.prototype.forEach.call(curBox.querySelectorAll('[data-sms-row-key]'), function(el) {
                                    if (el.getAttribute('data-sms-modem') !== (item.modemId || '')) return;
                                    if ((el.getAttribute('data-sms-iccid') || '') !== (item.iccid || '')) return;
                                    var elStore = el.getAttribute('data-sms-store') || '';
                                    if (elStore && elStore !== storeCode) return;
                                    var elFp = el.getAttribute('data-sms-fp') || '';
                                    var elKey = el.getAttribute('data-sms-row-key') || '';
                                    var elIds = String(el.getAttribute('data-sms-ids') || '').split(',').map(function(x) { return x.trim(); }).filter(Boolean);
                                    var exactIdsMatch = (elKey === rowTargetKey) || (elIds.length > 0 && elIds.every(function(sid) { return Boolean(delIdMap[sid]); }));
                                    var fpMatch = Boolean(item.fingerprint && elFp && elFp === item.fingerprint);
                                    if (exactIdsMatch || fpMatch) {
                                        if (el.remove) el.remove();
                                    }
                                });
                            }
                            if (!sameIdentity || delState.globalActive > 0) {
                                if (sameIdentity && typeof onInboxRefresh.markPendingRefreshAfterScan === 'function') onInboxRefresh.markPendingRefreshAfterScan();
                                return;
                            }
                        }
                        if (typeof onInboxRefresh.hasNonDeleteInFlight === 'function' && onInboxRefresh.hasNonDeleteInFlight()) {
                            if (typeof onInboxRefresh.markPendingRefreshAfterScan === 'function') onInboxRefresh.markPendingRefreshAfterScan();
                            return;
                        }
                        var box = document.getElementById('modem-ctrl-sms-inbox');
                        if (box) {
                            var reqGen = (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.beginRequest === 'function') ? onInboxRefresh.beginRequest(true) : null;
                            var fetchCommitSeq = (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.getDeleteCommitSeq === 'function') ? onInboxRefresh.getDeleteCommitSeq() : null;
                            callFetchSMS().then(function(rep) {
                                if (reqGen !== null && typeof onInboxRefresh.isRequestCurrent === 'function' && !onInboxRefresh.isRequestCurrent(reqGen)) return;
                                if (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.hasSingleDeleteInFlight === 'function' && onInboxRefresh.hasSingleDeleteInFlight(snapAtClick)) return;
                                if (!rep || rep.success !== true) {
                                    ui.addNotification(null, E('p', ['⚠️ Đã xóa tin nhắn (' + idStr + '), nhưng không làm mới được hộp thư (' + ((rep && rep.message) || 'modem bận') + ') — giữ nguyên các tin còn lại!']), 'warning');
                                    return;
                                }
                                var nextMid = (typeof rep.modem_id === 'string') ? rep.modem_id : '';
                                var nextData = (rep.inbox_data && rep.inbox_data.version === 2) ? rep.inbox_data : (rep.inbox || '');
                                if (typeof onInboxRefresh === 'function') onInboxRefresh(nextData, nextMid, null, rep, fetchCommitSeq);
                                var renderMid = (typeof onInboxRefresh.getInboxModemId === 'function') ? onInboxRefresh.getInboxModemId() : nextMid;
                                box.innerHTML = '';
                                parseAndRenderSMS(nextData, renderMid, onInboxRefresh).forEach(function(n) { box.appendChild(n); });
                            }).catch(function() {
                                if (reqGen !== null && typeof onInboxRefresh.isRequestCurrent === 'function' && !onInboxRefresh.isRequestCurrent(reqGen)) return;
                                ui.addNotification(null, E('p', ['⚠️ Đã xóa tin nhắn (' + idStr + '), nhưng lỗi làm mới hộp thư — giữ nguyên các tin còn lại!']), 'warning');
                            });
                        }
                    }).catch(function(err) {
                        var delState = (typeof onInboxRefresh === 'function' && typeof onInboxRefresh.endSingleDelete === 'function') ? onInboxRefresh.endSingleDelete(snapAtClick, false) : { active: 0, dirty: false, globalActive: 0 };
                        var sameSnap = (snapAtClick === null || typeof onInboxRefresh.getSnapshotGen !== 'function' || snapAtClick === onInboxRefresh.getSnapshotGen());
                        if (sameSnap) {
                            if (btn) btn.disabled = false;
                            ui.addNotification(null, E('p', ['❌ Lỗi xóa tin nhắn: ' + err]), 'error');
                        }
                        if (delState.dirty && delState.active === 0 && typeof onInboxRefresh.hasNonDeleteInFlight === 'function' && !onInboxRefresh.hasNonDeleteInFlight()) {
                            if (typeof onInboxRefresh.triggerPostDeleteRefresh === 'function') onInboxRefresh.triggerPostDeleteRefresh();
                        }
                    });
                }
            }, '🗑️ Xóa')
            : E('button', {
                class: 'btn cbi-button',
                disabled: true,
                title: 'Chỉ cho phép xóa lẻ khi có dữ liệu hộp thư có cấu trúc (SM/ME + modem_id + fingerprint). Hãy bấm Quét Lại Tin!',
                style: 'font-size: 11.5px; padding: 3px 10px; font-weight: 700; border-radius: 6px; opacity: 0.55; cursor: not-allowed;'
            }, isMt ? '🔒 Không xóa lẻ (MT)' : '🔒 Không xóa lẻ');
        }

        row = E('div', {
            'data-sms-row-key': stCode + '|' + item.rawIds.join(','),
            'data-sms-modem': item.modemId || '',
            'data-sms-iccid': item.iccid || '',
            'data-sms-fp': item.fingerprint || '',
            'data-sms-store': stCode,
            'data-sms-ids': item.rawIds.join(','),
            style: 'background: #ffffff; border: 1.5px solid #e2e8f0; border-radius: 10px; padding: 14px 18px; display: flex; flex-direction: column; gap: 8px; box-shadow: 0 1px 3px rgba(0,0,0,0.05); margin-bottom: 8px;'
        }, [
            E('div', { style: 'display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 8px;' }, [
                E('div', { style: 'display: flex; align-items: center; gap: 8px;' }, [
                    E('span', {
                        style: 'display: inline-flex; align-items: center; gap: 4px; padding: 2px 8px; border-radius: 6px; font-size: 11.5px; font-weight: 750; background: ' + badgeBg + '; color: ' + badgeColor + '; border: 1px solid ' + badgeBorder + ';'
                    }, [ badgeIcon + ' ' + badgeText ]),
                    E('span', { style: 'font-weight: 850; font-size: 14px; color: #0f172a;' }, ['Từ: ' + item.from])
                ]),
                E('span', { style: 'font-size: 12px; color: #64748b; font-weight: 600;' }, [item.datetime || 'Vừa xong'])
            ]),
            bodyContentNode,
            E('div', { style: 'display: flex; justify-content: flex-end; gap: 8px;' }, [
                E('button', {
                    class: 'btn cbi-button',
                    style: 'font-size: 11.5px; padding: 3px 10px; font-weight: 700; border-radius: 6px; background: #f1f5f9; color: #334155; border: 1px solid #cbd5e1; cursor: pointer;',
                    click: function() {
                        if (isLooseMulti) {
                            var labeledList = item.partSlots.map(function(ps, idx) {
                                var pNum = ps.part || (idx + 1);
                                var pId = ps.id || '?';
                                var pBody = String(ps.body || '').replace(/\\n/g, '\n').replace(/\\r/g, '').trim();
                                return '[Phần #' + pNum + ' • Ô lưu #' + pId + ' (' + stCode + ')' + (ps.datetime ? (' • ' + ps.datetime) : '') + ']\n' + pBody;
                            }).join('\n\n---\n\n');
                            copyTextWithFeedback(labeledList, '📋 Đã sao chép danh sách từng phần gốc!');
                        } else {
                            copyTextWithFeedback(item.fullBody || '', '📋 Đã sao chép nội dung tin nhắn!');
                        }
                    }
                }, isLooseMulti ? '📋 Sao Chép Danh Sách Phần' : '📋 Sao Chép'),
                deleteBtnNode
            ])
        ]);
        cards.push(row);
    });
    return cards;
}

return baseclass.extend({
    renderPane: function(ctx) {
        var smsRes = ctx.smsRes || {};
        var simMgrData = ctx.simMgrData || {};
        var rfStatus = ctx.rfStatus || {};
        var activePort = ctx.getActivePort();
        var inboxModemId = '';
        var inboxIccid = '';
        var inboxImei = '';
        var inboxTgen = '';
        var inboxIserial = '';
        var inboxBackend = 'at';
        var inboxPort = activePort || '';
        var inboxSnapshotGen = 0;
        var inboxReqGen = 0;
        var portBadgeTop = E('span', { style: 'font-size: 12px; color: #64748b; font-weight: 600;' }, ['Cổng AT: ' + activePort]);
        var portBadgeSub = E('span', { style: 'margin-left: 10px; font-weight: 600; color: #64748b; font-size: 12px;' }, ['• Cổng AT: ' + activePort]);
        ctx.onPortChange(function(newP) {
            activePort = newP || '';
            inboxPort = activePort;
            inboxReqGen += 1;
            inboxSnapshotGen += 1;
            inboxModemId = '';
            inboxIccid = '';
            inboxImei = '';
            inboxTgen = '';
            inboxIserial = '';
            deletedSmsKeys = {};
            singleDeleteState = { snapGen: inboxSnapshotGen, active: 0, dirty: false };
            portBadgeTop.textContent = 'Cổng AT: ' + newP;
            portBadgeSub.textContent = '• Cổng AT: ' + newP;
        });

        // ---------------- TAB 1: QUẢN LÝ SIM & SMS ----------------
        var isMasked = true;
        var activeIccidFull = simMgrData.active_iccid || '';
        var activeIccidMasked = simMgrData.masked_iccid || (activeIccidFull ? activeIccidFull.substring(0, 6) + '******' + activeIccidFull.substring(activeIccidFull.length - 4) : 'Chưa nhận diện');
        /* ==============================================================================
   === LOCKED: VERIFIED BY DOANDUY - DO NOT MODIFY ===
   QUY CHUẨN ĐIỀU KIỆN SIM HỢP LỆ TRÊN CONTROL.JS:
   NẾU KHÔNG CÓ SIM HOẶC SIM NGOÀI DANH MỤC -> isWhitelisted = false -> ẨN 100% CẤU HÌNH TỰ ĐỘNG!
   ============================================================================== */
        var hasValidIccid = !!(simMgrData.active_iccid && simMgrData.active_iccid !== 'Chưa phát hiện' && simMgrData.active_iccid !== 'Chua phat hien' && simMgrData.active_iccid.trim() !== '');
        var hasPhysicalSim = !!(hasValidIccid || (simMgrData.masked_iccid && /[0-9]{4}/.test(simMgrData.masked_iccid)) || smsRes.sim_detected === 1 || smsRes.sim_detected === true || (smsRes.inbox_data && smsRes.inbox_data.iccid && String(smsRes.inbox_data.iccid).length >= 18));
        var isWhitelisted = (typeof simMgrData.is_whitelisted === 'boolean') ? !!(simMgrData.is_whitelisted && hasValidIccid) : !!(smsRes && smsRes.is_authenticated === 1 && hasValidIccid);

        var iccidTextSpan = E('span', {
            id: 'modem-active-iccid-span',
            style: 'font-size: 13px; font-weight: 750; font-family: monospace; background: #f1f5f9; padding: 4px 10px; border-radius: 4px; border: 1px solid #cbd5e1;'
        }, [activeIccidMasked]);

        var toggleMaskBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 11.5px; padding: 3px 8px; font-weight: 600;',
            click: function() {
                isMasked = !isMasked;
                iccidTextSpan.textContent = isMasked ? activeIccidMasked : activeIccidFull;
            }
        }, '👁️ Hiện/Ẩn Số');

        // BẢO MẬT TUYỆT ĐỐI THEO LỆNH ANH DUY:
        // SIM NGOÀI DANH MỤC: ẨN HOÀN TOÀN MỤC HẸN GIỜ GỬI TIN NHẮN & LỊCH GIA HẠN!
        var scheduleSectionNode;
        if (isWhitelisted) {
            var currentSchedTime = simMgrData.schedule_time || '01:25:30';
            var nextEpoch = parseInt(simMgrData.next_send_epoch || 0, 10) || 0;
            var nextSendDate = simMgrData.next_send_date || '';
            function monoNowSec() {
                return (window.performance && typeof window.performance.now === 'function')
                    ? (window.performance.now() / 1000)
                    : (Date.now() / 1000);
            }
            var serverBaseEpoch = 0;
            var serverBaseMono = monoNowSec();
            var lastSyncMono = monoNowSec();
            var syncInFlight = false;
            function syncServerClock(ep) {
                var parsed = parseInt(ep || 0, 10);
                if (parsed > 1700000000) {
                    serverBaseEpoch = parsed;
                    serverBaseMono = monoNowSec();
                }
            }
            function estServerNowSec() {
                if (serverBaseEpoch > 1700000000) {
                    return Math.floor(serverBaseEpoch + Math.max(0, monoNowSec() - serverBaseMono));
                }
                return Math.floor(Date.now() / 1000);
            }
            syncServerClock(simMgrData.server_epoch);
            var autoRollEnabled = (simMgrData.auto_roll !== false && simMgrData.auto_roll !== 0);

            var countdownSpan = E('span', {
                style: 'font-size: 12.5px; font-weight: 750; color: #d97706; background: #fffbeb; padding: 4px 10px; border-radius: 6px; border: 1px solid #fef3c7;'
            }, '⏳ Đang tính toán...');

            var txPhaseLabels = {
                idle: { text: '⚪ Chờ lịch', bg: '#f1f5f9', fg: '#475569' },
                submitting: { text: '🟡 Đang gửi SMS', bg: '#fef9c3', fg: '#854d0e' },
                awaiting_confirmation: { text: '🟠 Trạng thái cũ (cần kiểm tra)', bg: '#ffedd5', fg: '#9a3412' },
                confirm_pending: { text: '🟠 Chờ gửi Y (4s)', bg: '#ffedd5', fg: '#9a3412' },
                confirm_submitting: { text: '🟠 Đang gửi xác nhận Y', bg: '#ffedd5', fg: '#9a3412' },
                submitted: { text: '🔵 Đã gửi gói + Y', bg: '#dbeafe', fg: '#1e40af' },
                renewed: { text: '🟢 Đã gia hạn', bg: '#dcfce7', fg: '#166534' },
                failed: { text: '🔴 Thất bại', bg: '#fee2e2', fg: '#991b1b' },
                uncertain: { text: '🟣 Cần kiểm tra (chống gửi đúp)', bg: '#f3e8ff', fg: '#6b21a8' }
            };
            var txBadgeSpan = E('span', {
                style: 'font-size: 11.5px; font-weight: 750; padding: 3px 9px; border-radius: 6px;'
            }, '');

            var rollHistSpan = E('span', {
                style: 'font-size: 11.5px; color: #475569; font-family: monospace; font-weight: 600;'
            }, '');

            function renderSimMeta(st) {
                if (!st) return;
                if (typeof st.active_iccid === 'string' && st.active_iccid.trim() !== '') {
                    activeIccidFull = st.active_iccid.trim();
                    activeIccidMasked = st.masked_iccid || (activeIccidFull.substring(0, 6) + '******' + activeIccidFull.substring(activeIccidFull.length - 4));
                    if (iccidTextSpan) iccidTextSpan.textContent = isMasked ? activeIccidMasked : activeIccidFull;
                }
                if (st.schedule_time && st.schedule_time !== 'KHONG_LEN_LICH') {
                    currentSchedTime = st.schedule_time;
                    if (schedTimeInput) schedTimeInput.value = currentSchedTime;
                }
                if (typeof st.next_send_epoch === 'number' || typeof st.next_send_epoch === 'string') {
                    nextEpoch = parseInt(st.next_send_epoch, 10) || 0;
                }
                if (typeof st.next_send_date === 'string') nextSendDate = st.next_send_date;
                syncServerClock(st.server_epoch);
                var ph = txPhaseLabels[st.tx_phase || 'idle'] || txPhaseLabels.idle;
                txBadgeSpan.textContent = ph.text + (st.tx_date ? (' (' + st.tx_date + ')') : '');
                txBadgeSpan.style.background = ph.bg;
                txBadgeSpan.style.color = ph.fg;
                var hist = Array.isArray(st.roll_history) ? st.roll_history : [];
                rollHistSpan.textContent = hist.length > 0
                    ? ('🎲 Lịch sử quay số gần đây: ' + hist.join(' • '))
                    : '🎲 Lịch sử quay số: sẽ tự quay Giờ:Phút:Giây ngẫu nhiên (cách giờ cũ ≥15 phút) sau lần gửi đầu tiên';
                var lb = document.getElementById('sms-renew-log-box');
                if (lb && st.last_renew_log) lb.textContent = st.last_renew_log;
            }

            function triggerPeriodicSync(nowMono) {
                if (syncInFlight || (document && document.hidden)) return;
                syncInFlight = true;
                lastSyncMono = nowMono;
                callSimGetState().then(function(st) {
                    syncInFlight = false;
                    if (st && st.status === 'success') renderSimMeta(st);
                }).catch(function() {
                    syncInFlight = false;
                });
            }

            var cdTimer = null;
            function updateLiveCountdown() {
                if (cdTimer && !document.contains(countdownSpan)) {
                    clearInterval(cdTimer);
                    cdTimer = null;
                    return;
                }
                var nowMono = monoNowSec();
                var nowE = estServerNowSec();
                if (nextEpoch > nowE) {
                    var diff = nextEpoch - nowE;
                    var ch = Math.floor(diff / 3600);
                    var cm = Math.floor((diff % 3600) / 60);
                    var cs = diff % 60;
                    countdownSpan.textContent = '⏳ Còn ' + ch + 'h ' + cm + 'p ' + cs + 's' + (nextSendDate ? (' (' + nextSendDate + ')') : '');
                    if (nowMono - lastSyncMono >= 60) {
                        triggerPeriodicSync(nowMono);
                    }
                } else {
                    countdownSpan.textContent = (nextEpoch > 0)
                        ? '✅ Đang xử lý / chờ chốt lịch ngày mai...'
                        : '⏸️ Chưa có lịch kích hoạt / đang đồng bộ...';
                    if (nowMono - lastSyncMono >= 15) {
                        triggerPeriodicSync(nowMono);
                    }
                }
            }

            var schedTimeInput = E('input', {
                type: 'text',
                class: 'cbi-input-text',
                value: currentSchedTime,
                placeholder: '01:25:30',
                style: 'width: 105px; height: 36px; text-align: center; font-weight: 800; font-family: monospace; border-radius: 6px; font-size: 13.5px;'
            });

            renderSimMeta(simMgrData);
            updateLiveCountdown();
            cdTimer = setInterval(updateLiveCountdown, 1000);

            var saveSchedBtn = E('button', {
                class: 'btn cbi-button cbi-button-action',
                style: 'font-size: 12.5px; font-weight: 750; padding: 6px 14px; border-radius: 6px;',
                click: function() {
                    var val = schedTimeInput.value.trim();
                    if (!val.match(/^[0-9]{2}:[0-9]{2}:[0-9]{2}$/)) {
                        alert('Định dạng giờ phải là HH:MM:SS (ví dụ 01:25:30)!');
                        return;
                    }
                    saveSchedBtn.textContent = '⏳ Đang lưu...';
                    callSimSaveTime(val)
                        .then(function(res) {
                            saveSchedBtn.textContent = '💾 Lưu Giờ Gửi';
                            if (res && res.status === 'success') {
                                ui.addNotification(null, E('p', ['✅ ' + res.message]), 'info');
                                if (res.next_send_epoch) nextEpoch = parseInt(res.next_send_epoch, 10);
                                if (res.next_send_date) nextSendDate = res.next_send_date;
                                if (res.schedule_time) schedTimeInput.value = res.schedule_time;
                                updateLiveCountdown();
                            } else {
                                ui.addNotification(null, E('p', ['❌ ' + ((res && res.message) || 'Lỗi')]), 'error');
                            }
                        }).catch(function(err) {
                            saveSchedBtn.textContent = '💾 Lưu Giờ Gửi';
                            ui.addNotification(null, E('p', ['❌ Lỗi: ' + err]), 'error');
                        });
                }
            }, '💾 Lưu Giờ Gửi');

            var rollNowBtn = E('button', {
                class: 'btn cbi-button',
                style: 'font-size: 12.5px; font-weight: 750; padding: 6px 14px; border-radius: 6px; background: #ede9fe; color: #5b21b6; border: 1.5px solid #c4b5fd; cursor: pointer;',
                click: function() {
                    rollNowBtn.disabled = true;
                    rollNowBtn.textContent = '🎲 Đang quay số...';
                    callSimRollNextTime().then(function(res) {
                        rollNowBtn.disabled = false;
                        rollNowBtn.textContent = '🎲 Quay Số Giờ Mới';
                        if (res && res.status === 'success') {
                            ui.addNotification(null, E('p', ['✅ ' + res.message]), 'info');
                            if (res.schedule_time) schedTimeInput.value = res.schedule_time;
                            if (res.next_send_epoch) nextEpoch = parseInt(res.next_send_epoch, 10);
                            if (res.next_send_date) nextSendDate = res.next_send_date;
                            updateLiveCountdown();
                            callSimGetState().then(function(st) { if (st && st.status === 'success') renderSimMeta(st); }).catch(function() {});
                        } else {
                            ui.addNotification(null, E('p', ['❌ ' + ((res && res.message) || 'Quay số thất bại')]), 'error');
                        }
                    }).catch(function(err) {
                        rollNowBtn.disabled = false;
                        rollNowBtn.textContent = '🎲 Quay Số Giờ Mới';
                        ui.addNotification(null, E('p', ['❌ Lỗi quay số: ' + err]), 'error');
                    });
                }
            }, '🎲 Quay Số Giờ Mới');

            var autoRollChk = E('input', {
                type: 'checkbox',
                checked: autoRollEnabled,
                change: function() {
                    var targetEn = !!autoRollChk.checked;
                    autoRollChk.disabled = true;
                    callSimSetAutoRoll(targetEn).then(function(res) {
                        autoRollChk.disabled = false;
                        if (res && res.status === 'success') {
                            autoRollEnabled = targetEn;
                            ui.addNotification(null, E('p', ['✅ ' + res.message]), 'info');
                        } else {
                            autoRollChk.checked = autoRollEnabled;
                            ui.addNotification(null, E('p', ['❌ ' + ((res && res.message) || 'Không lưu được cấu hình quay số')]), 'error');
                        }
                    }).catch(function(err) {
                        autoRollChk.disabled = false;
                        autoRollChk.checked = autoRollEnabled;
                        ui.addNotification(null, E('p', ['❌ Lỗi: ' + err]), 'error');
                    });
                }
            });

            var savedPkg = simMgrData.sms_package || '5G150N';
            var savedDest = simMgrData.sms_recipient || '191';
            var savedRev = simMgrData.config_rev || '';
            var schedPkgInput = E('input', {
                type: 'text',
                class: 'cbi-input-text',
                value: savedPkg,
                placeholder: '5G150N',
                style: 'width: 100px; height: 36px; text-align: center; font-weight: 800; border-radius: 6px; font-size: 13.5px;'
            });

            var schedDestInput = E('input', {
                type: 'text',
                class: 'cbi-input-text',
                value: savedDest,
                placeholder: '191',
                style: 'width: 70px; height: 36px; text-align: center; font-weight: 800; border-radius: 6px; font-size: 13.5px;'
            });

            var savePkgBtn = E('button', {
                class: 'btn cbi-button cbi-button-action',
                style: 'font-size: 12.5px; font-weight: 750; padding: 6px 14px; border-radius: 6px;',
                click: function() {
                    var pkg = schedPkgInput.value.trim();
                    var dest = schedDestInput.value.trim();
                    if (!pkg || !dest) return alert('Vui lòng nhập cú pháp và số nhận!');
                    savePkgBtn.textContent = '⏳ Đang lưu...';
                    callSimSavePackage(pkg, dest)
                        .then(function(res) {
                            savePkgBtn.textContent = '💾 Lưu Cú Pháp';
                            if (res && res.status === 'success') {
                                savedPkg = res.package || pkg;
                                savedDest = res.dest || dest;
                                savedRev = res.config_rev || savedRev;
                                ui.addNotification(null, E('p', ['✅ ' + res.message]), 'info');
                            } else {
                                ui.addNotification(null, E('p', ['❌ ' + ((res && res.message) || 'Lỗi')]), 'error');
                            }
                        }).catch(function(err) {
                            savePkgBtn.textContent = '💾 Lưu Cú Pháp';
                            alert('Lỗi: ' + err);
                        });
                }
            }, '💾 Lưu Cú Pháp');

            var renewLogBox = E('div', {
                id: 'sms-renew-log-box',
                style: 'margin-top: 10px; background: #0f172a; color: #38bdf8; font-family: monospace; font-size: 11.5px; padding: 10px 14px; border-radius: 6px; line-height: 1.5; max-height: 120px; overflow-y: auto; white-space: pre-wrap;'
            }, [simMgrData.last_renew_log || 'Chưa có nhật ký gia hạn.']);

            var testRenewBtn = E('button', {
                class: 'btn cbi-button',
                style: 'font-size: 12px; font-weight: 750; padding: 6px 14px; border-radius: 6px; background: #16a34a; color: #ffffff; border: none; cursor: pointer; display: flex; align-items: center; gap: 6px;',
                click: function(ev) {
                    var curPkg = schedPkgInput ? schedPkgInput.value.trim() : savedPkg;
                    var curDest = schedDestInput ? schedDestInput.value.trim() : savedDest;
                    if (curPkg !== savedPkg || curDest !== savedDest) {
                        ui.addNotification(null, E('p', ['⚠️ Bạn vừa sửa cú pháp/số nhận (' + curPkg + ' -> ' + curDest + ') nhưng chưa bấm "💾 Lưu Cú Pháp"! Hãy lưu trước rồi bấm Gia Hạn Thử Ngay để tránh gửi sai gói đã lưu (' + savedPkg + ' -> ' + savedDest + ').']), 'warning');
                        return;
                    }
                    var shownIccid = activeIccidFull;
                    var shownMask = activeIccidMasked;
                    if (!confirm('⚡ Xác nhận gửi thử gia hạn gói đã lưu [' + savedPkg + '] → 4s → [Y] tới [' + savedDest + '] cho SIM [' + shownMask + '] → 10s → bật tắt máy bay/WWAN ngay bây giờ?')) return;
                    ev.target.disabled = true;
                    ev.target.textContent = '⏳ Đang kích hoạt...';
                    callSimTestSendNow(false, false, savedPkg, savedDest, savedRev, shownIccid)
                        .then(function(d) {
                            ev.target.disabled = false;
                            ev.target.textContent = '⚡ Gia Hạn Thử Ngay';
                            if (d && d.status === 'success') {
                                ui.addNotification(null, E('p', ['✅ ' + d.message]), 'info');
                                setTimeout(function() {
                                    callSimGetState()
                                        .then(function(data) {
                                            if (data && data.status === 'success') renderSimMeta(data);
                                        }).catch(function() {});
                                }, 3500);
                            } else if (d && d.code === 'already_sent_today') {
                                if (confirm('⚠️ ' + d.message + '\n\nBạn có CHẮC CHẮN muốn gửi đè lại gói [' + savedPkg + ' -> ' + savedDest + '] cho SIM [' + shownMask + '] không?')) {
                                    callSimTestSendNow(true, false, savedPkg, savedDest, savedRev, shownIccid).then(function(d2) {
                                        ui.addNotification(null, E('p', [(d2 && d2.status === 'success' ? '✅ ' : '❌ ') + ((d2 && d2.message) || 'Hoàn tất')]), (d2 && d2.status === 'success') ? 'info' : 'error');
                                    }).catch(function(err) { ui.addNotification(null, E('p', ['❌ Lỗi: ' + err]), 'error'); });
                                }
                            } else {
                                ui.addNotification(null, E('p', ['❌ ' + ((d && d.message) || 'Lỗi gửi SMS')]), 'error');
                            }
                        }).catch(function(err) {
                            ev.target.disabled = false;
                            ev.target.textContent = '⚡ Gia Hạn Thử Ngay';
                            ui.addNotification(null, E('p', ['❌ Lỗi: ' + err]), 'error');
                        });
                }
            }, '⚡ Gia Hạn Thử Ngay');

            scheduleSectionNode = E('div', {
                style: 'background: #f0fdf4; border: 1.5px solid #86efac; border-radius: 8px; padding: 14px 16px; margin-bottom: 16px;'
            }, [
                E('div', { style: 'display: flex; justify-content: space-between; align-items: center; margin-bottom: 12px; flex-wrap: wrap; gap: 8px;' }, [
                    E('div', { style: 'display: flex; align-items: center; gap: 8px; flex-wrap: wrap;' }, [
                        E('span', { style: 'font-size: 16px;' }, '⏰'),
                        E('span', { style: 'font-weight: 800; font-size: 14px; color: #166534;' }, 'Lịch SMS Tự Động Gia Hạn (Khung giờ vàng 00:20:00 - 05:38:30 sáng)'),
                        countdownSpan,
                        txBadgeSpan
                    ]),
                    testRenewBtn
                ]),
                E('div', { style: 'display: flex; align-items: center; gap: 10px; flex-wrap: wrap; margin-bottom: 8px;' }, [
                    E('span', { style: 'font-size: 13px; font-weight: 700; color: #334155;' }, 'Giờ gửi kế tiếp:'),
                    schedTimeInput,
                    saveSchedBtn,
                    rollNowBtn,
                    E('label', { style: 'display: inline-flex; align-items: center; gap: 6px; font-size: 12.5px; font-weight: 700; color: #166534; cursor: pointer; background: #dcfce7; padding: 5px 10px; border-radius: 6px; border: 1px solid #86efac;' }, [
                        autoRollChk,
                        'Tự quay số giờ:phút:giây ngày mai'
                    ])
                ]),
                E('div', { style: 'margin-bottom: 8px;' }, [ rollHistSpan ]),
                E('div', { style: 'display: flex; align-items: center; gap: 10px; flex-wrap: wrap; margin-bottom: 8px;' }, [
                    E('span', { style: 'font-size: 13px; font-weight: 700; color: #334155;' }, 'Cú pháp gói cước gia hạn:'),
                    schedPkgInput,
                    E('span', { style: 'font-size: 13px; font-weight: 700; color: #334155;' }, 'gửi tới'),
                    schedDestInput,
                    savePkgBtn,
                    E('span', { style: 'font-size: 12px; color: #64748b;' }, '• Mặc định: 5G150N gửi 191')
                ]),
                E('div', { style: 'font-size: 12px; color: #0369a1; background: #e0f2fe; padding: 6px 10px; border-radius: 6px; border: 1px solid #bae6fd;' }, [
                    E('b', {}, '💡 Quy trình Multi-SIM trực tiếp & chống trùng giờ: '),
                    'Đúng giờ gửi gói cước tới 191 ➔ Chờ 4 giây gửi trực tiếp Y tới 191 (không cần chờ hộp thư SMS) ➔ Chờ 10 giây bật tắt chế độ máy bay / khởi động lại WWAN làm mới IP ➔ Tự quay số ngẫu nhiên ngày mai (00:20:00–05:38:00, lệch ≥15 phút; giờ cố định tới 05:38:30)!'
                ]),
                renewLogBox
            ]);
        } else {
            // Khi SIM KHÔNG nằm trong danh mục hợp lệ: Ẩn hoàn toàn mục hẹn giờ gửi tin nhắn!
            scheduleSectionNode = E('div', {
                style: 'display: none;'
            });
        }

        var vipImeiInput = E('input', {
            type: 'text',
            class: 'cbi-input-text',
            value: (rfStatus && rfStatus.imei) ? rfStatus.imei : '',
            placeholder: 'Nhập 15 số IMEI',
            style: 'width: 190px; height: 34px; font-weight: 800; font-family: monospace; border-radius: 6px; font-size: 13px;'
        });

        var saveVipImeiBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-size: 12px; font-weight: 750; padding: 5px 14px; border-radius: 6px;',
            click: function() {
                var im = vipImeiInput.value.trim();
                var liveCard = (rfStatus && rfStatus.card_id) ? rfStatus.card_id : '';
                if (!im.match(/^[0-9]{15}$/)) {
                    alert('Số IMEI phải gồm đúng 15 chữ số!');
                    return;
                }
                var submitVipImei = function(cardId) {
                    saveVipImeiBtn.disabled = true;
                    saveVipImeiBtn.textContent = '⏳ Đang lưu...';
                    callChangeIMEI(im, 'auto', cardId).then(function(res) {
                        saveVipImeiBtn.disabled = false;
                        saveVipImeiBtn.textContent = '💾 Lưu Số IMEI';
                        ui.addNotification(null, E('p', [(res && res.success ? '✅ ' : '❌ ') + ((res && res.message) || 'Đã cập nhật số IMEI thiết bị!')]), (res && res.success) ? 'info' : 'error');
                    }).catch(function(err) {
                        saveVipImeiBtn.disabled = false;
                        saveVipImeiBtn.textContent = '💾 Lưu Số IMEI';
                        alert('Lỗi: ' + err);
                    });
                };
                if (liveCard) {
                    submitVipImei(liveCard);
                    return;
                }
                saveVipImeiBtn.disabled = true;
                saveVipImeiBtn.textContent = '⏳ Đang nhận diện...';
                callGetRfStatus().then(function(fresh) {
                    saveVipImeiBtn.disabled = false;
                    saveVipImeiBtn.textContent = '💾 Lưu Số IMEI';
                    if (fresh && typeof fresh === 'object') {
                        rfStatus = fresh;
                        ctx.rfStatus = fresh;
                    }
                    var cardNow = (rfStatus && rfStatus.card_id) ? rfStatus.card_id : '';
                    if (!cardNow) {
                        alert('Chưa xác định được danh tính card modem hiện tại (card_id). Vui lòng kiểm tra cổng AT và tải lại trang trước khi đổi IMEI!');
                        return;
                    }
                    submitVipImei(cardNow);
                }).catch(function() {
                    saveVipImeiBtn.disabled = false;
                    saveVipImeiBtn.textContent = '💾 Lưu Số IMEI';
                    alert('Chưa xác định được danh tính card modem hiện tại (card_id). Vui lòng kiểm tra cổng AT và tải lại trang trước khi đổi IMEI!');
                });
            }
        }, '💾 Lưu Số IMEI');

        var simIccidSection = null;
        if (isWhitelisted) {
            simIccidSection = E('div', {
                style: 'background: #ffffff; border: 1.5px solid #cbd5e1; border-radius: 8px; padding: 14px 16px; margin-bottom: 16px;'
            }, [
                E('div', { style: 'display: flex; justify-content: space-between; align-items: center; border-bottom: 1px solid #f1f5f9; padding-bottom: 8px; margin-bottom: 12px; flex-wrap: wrap; gap: 8px;' }, [
                    E('div', { style: 'display: flex; align-items: center; gap: 8px;' }, [
                        E('span', { style: 'font-size: 18px;' }, '💳'),
                        E('span', { style: 'font-weight: 800; font-size: 15px; color: #0f172a;' }, 'Thông Tin SIM & Thiết Bị')
                    ]),
                    portBadgeTop
                ]),
                E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(280px, 1fr)); gap: 14px;' }, [
                    E('div', {}, [
                        E('div', { style: 'font-size: 12.5px; font-weight: 700; color: #475569; margin-bottom: 4px;' }, '📱 Mã ICCID Đang Gắn:'),
                        E('div', { style: 'display: flex; align-items: center; gap: 8px;' }, [ iccidTextSpan, toggleMaskBtn ])
                    ]),
                    E('div', { style: 'display: flex; align-items: center; gap: 8px; flex-wrap: wrap;' }, [
                        E('span', { style: 'font-size: 12.5px; font-weight: 750; color: #1e293b;' }, '📱 Số IMEI Thiết Bị:'),
                        vipImeiInput,
                        saveVipImeiBtn
                    ])
                ])
            ]);
        } else {
            simIccidSection = null;
        }

        var nonDeleteReqGen = 0;
        var nonDeleteInFlight = 0;
        var globalActiveDeletes = 0;
        var deleteCommitSeq = 0;
        var pendingRefreshAfterScan = false;
        var deletedSmsKeys = {};
        var singleDeleteState = { snapGen: 0, active: 0, dirty: false };
        function syncInboxIdentity(payload, fallbackMid, fallbackPort, rawRes, scanCommitSeq) {
            var prevMid = inboxModemId;
            var prevIccid = inboxIccid;
            var prevPort = inboxPort;
            inboxSnapshotGen += 1;
            singleDeleteState = { snapGen: inboxSnapshotGen, active: 0, dirty: false };
            if (payload && typeof payload === 'object' && payload.version === 2) {
                inboxModemId = (typeof payload.modem_id === 'string' && payload.modem_id) ? payload.modem_id : (fallbackMid || '');
                inboxIccid = (typeof payload.iccid === 'string') ? payload.iccid : '';
                inboxImei = (typeof payload.imei === 'string') ? payload.imei.replace(/[^0-9]/g, '') : ((rawRes && typeof rawRes.imei === 'string') ? rawRes.imei.replace(/[^0-9]/g, '') : '');
                inboxTgen = (typeof payload.transport_gen === 'string') ? payload.transport_gen : ((rawRes && typeof rawRes.transport_gen === 'string') ? rawRes.transport_gen : '');
                inboxIserial = (typeof payload.iserial === 'string') ? payload.iserial : ((rawRes && typeof rawRes.iserial === 'string') ? rawRes.iserial : '');
                inboxBackend = (typeof payload.backend === 'string' && payload.backend) ? payload.backend : 'at';
            } else {
                inboxModemId = fallbackMid || '';
                inboxIccid = '';
                inboxImei = (rawRes && typeof rawRes.imei === 'string') ? rawRes.imei.replace(/[^0-9]/g, '') : '';
                inboxTgen = (rawRes && typeof rawRes.transport_gen === 'string') ? rawRes.transport_gen : '';
                inboxIserial = (rawRes && typeof rawRes.iserial === 'string') ? rawRes.iserial : '';
                inboxBackend = 'at';
            }
            inboxPort = (typeof fallbackPort === 'string' && fallbackPort) ? fallbackPort : ((ctx && typeof ctx.getActivePort === 'function' ? ctx.getActivePort() : activePort) || '');
            if (inboxModemId !== prevMid || inboxIccid !== prevIccid || inboxPort !== prevPort) {
                deletedSmsKeys = {};
            } else if (typeof scanCommitSeq === 'number') {
                Object.keys(deletedSmsKeys).forEach(function(k) {
                    var rec = deletedSmsKeys[k];
                    if ((typeof rec === 'object' && rec ? rec.seq : rec) <= scanCommitSeq) delete deletedSmsKeys[k];
                });
            }
        }
        syncInboxIdentity.markDeleted = function(stCode, ids, portOverride, iccidOverride, fpOverride) {
            var p = (typeof portOverride === 'string' && portOverride) ? portOverride : (inboxPort || '');
            var ic = (typeof iccidOverride === 'string') ? iccidOverride : (inboxIccid || '');
            var fp = (typeof fpOverride === 'string') ? fpOverride : '';
            deleteCommitSeq += 1;
            var seq = deleteCommitSeq;
            (Array.isArray(ids) ? ids : [ids]).forEach(function(id) {
                var sid = String(id || '').trim();
                if (sid) deletedSmsKeys[p + '|' + ic + '|' + String(stCode || '') + '|' + sid] = { seq: seq, fp: fp };
            });
        };
        syncInboxIdentity.isDeleted = function(stCode, ids, portOverride, iccidOverride, fpOverride) {
            var p = (typeof portOverride === 'string' && portOverride) ? portOverride : (inboxPort || '');
            var ic = (typeof iccidOverride === 'string') ? iccidOverride : (inboxIccid || '');
            var fp = (typeof fpOverride === 'string') ? fpOverride : '';
            var arr = (Array.isArray(ids) ? ids : [ids]).map(function(id) { return String(id || '').trim(); }).filter(Boolean);
            return arr.length > 0 && arr.every(function(sid) {
                var k = p + '|' + ic + '|' + String(stCode || '') + '|' + sid;
                if (!Object.prototype.hasOwnProperty.call(deletedSmsKeys, k)) return false;
                var rec = deletedSmsKeys[k];
                if (fp && rec && rec.fp && rec.fp !== fp) return false;
                return true;
            });
        };
        syncInboxIdentity.getInboxIccid = function() {
            return inboxIccid;
        };
        syncInboxIdentity.clearDeleted = function() {
            deletedSmsKeys = {};
        };
        syncInboxIdentity.getInboxPort = function() {
            return inboxPort;
        };
        syncInboxIdentity.getDeleteCommitSeq = function() {
            return deleteCommitSeq;
        };
        syncInboxIdentity.beginRequest = function(fromSingleDelete) {
            inboxReqGen += 1;
            if (!fromSingleDelete) nonDeleteReqGen += 1;
            return inboxReqGen;
        };
        syncInboxIdentity.beginNonDeleteScan = function() {
            inboxReqGen += 1;
            nonDeleteReqGen += 1;
            nonDeleteInFlight += 1;
            return { reqGen: inboxReqGen, commitSeq: deleteCommitSeq, closed: false };
        };
        syncInboxIdentity.endNonDeleteScan = function(scanCtx) {
            if (!scanCtx || scanCtx.closed) return false;
            scanCtx.closed = true;
            if (nonDeleteInFlight > 0) nonDeleteInFlight -= 1;
            var changed = pendingRefreshAfterScan || (deleteCommitSeq !== scanCtx.commitSeq);
            if (changed && nonDeleteInFlight === 0 && globalActiveDeletes === 0) {
                pendingRefreshAfterScan = false;
                return true;
            }
            return false;
        };
        syncInboxIdentity.hasNonDeleteInFlight = function() {
            return nonDeleteInFlight > 0;
        };
        syncInboxIdentity.markPendingRefreshAfterScan = function() {
            pendingRefreshAfterScan = true;
        };
        syncInboxIdentity.getInboxModemId = function() {
            return inboxModemId;
        };
        syncInboxIdentity.isRequestCurrent = function(g) {
            return g === inboxReqGen;
        };
        syncInboxIdentity.getReqGen = function() {
            return inboxReqGen;
        };
        syncInboxIdentity.getNonDeleteReqGen = function() {
            return nonDeleteReqGen;
        };
        syncInboxIdentity.beginSingleDelete = function(snapGen) {
            globalActiveDeletes += 1;
            if (snapGen !== inboxSnapshotGen) return;
            if (singleDeleteState.snapGen !== snapGen) singleDeleteState = { snapGen: snapGen, active: 0, dirty: false };
            singleDeleteState.active += 1;
        };
        syncInboxIdentity.endSingleDelete = function(snapGen, succeeded) {
            if (globalActiveDeletes > 0) globalActiveDeletes -= 1;
            if (succeeded) deleteCommitSeq += 1;
            if (snapGen !== inboxSnapshotGen || singleDeleteState.snapGen !== snapGen) {
                return { active: 0, dirty: Boolean(succeeded), globalActive: globalActiveDeletes };
            }
            if (singleDeleteState.active > 0) singleDeleteState.active -= 1;
            if (succeeded) singleDeleteState.dirty = true;
            return { active: singleDeleteState.active, dirty: singleDeleteState.dirty, globalActive: globalActiveDeletes };
        };
        syncInboxIdentity.hasSingleDeleteInFlight = function(snapGen) {
            return snapGen === inboxSnapshotGen && singleDeleteState.snapGen === snapGen && singleDeleteState.active > 0;
        };
        syncInboxIdentity.beginDeleteAll = function() {
            globalActiveDeletes += 1;
            inboxReqGen += 1;
            return inboxReqGen;
        };
        syncInboxIdentity.endDeleteAll = function() {
            if (globalActiveDeletes > 0) globalActiveDeletes -= 1;
        };
        syncInboxIdentity.getSnapshotGen = function() {
            return inboxSnapshotGen;
        };
        syncInboxIdentity.triggerPostDeleteRefresh = function() {
            var box = document.getElementById('modem-ctrl-sms-inbox');
            if (!box || globalActiveDeletes > 0 || nonDeleteInFlight > 0) return;
            var rGen = syncInboxIdentity.beginRequest(true);
            var scanCommitSeq = deleteCommitSeq;
            callFetchSMS().then(function(rep) {
                if (!syncInboxIdentity.isRequestCurrent(rGen)) return;
                if (globalActiveDeletes > 0 || nonDeleteInFlight > 0) return;
                if (!rep || rep.success !== true) return;
                var nextMid = (typeof rep.modem_id === 'string') ? rep.modem_id : '';
                var nextData = (rep.inbox_data && rep.inbox_data.version === 2) ? rep.inbox_data : (rep.inbox || '');
                syncInboxIdentity(nextData, nextMid, (ctx && typeof ctx.getActivePort === 'function') ? ctx.getActivePort() : activePort, rep, scanCommitSeq);
                box.innerHTML = '';
                parseAndRenderSMS(nextData, inboxModemId, syncInboxIdentity).forEach(function(n) { box.appendChild(n); });
            }).catch(function() {});
        };
        var initialInboxPayload = (smsRes && smsRes.inbox_data && smsRes.inbox_data.version === 2)
            ? smsRes.inbox_data
            : (typeof smsRes.inbox === 'string' ? smsRes.inbox : JSON.stringify(smsRes.inbox));
        inboxReqGen += 1;
        syncInboxIdentity(initialInboxPayload, (smsRes && typeof smsRes.modem_id === 'string') ? smsRes.modem_id : '', activePort, smsRes);
        var inboxContainer = E('div', {
            id: 'modem-ctrl-sms-inbox',
            style: 'height: auto; max-height: 520px; overflow-y: auto; display: flex; flex-direction: column; gap: 8px; width: 100%; box-sizing: border-box; margin-top: 10px;'
        }, parseAndRenderSMS(initialInboxPayload, inboxModemId, syncInboxIdentity));

        var smsTargetInput = E('input', { type: 'text', class: 'cbi-input-text', placeholder: 'Người nhận (vd: 191 hoặc số điện thoại)', style: 'width: 100%; margin-bottom: 8px; font-weight: 700; height: 38px; border-radius: 6px;' });
        var smsMsgInput = E('input', { type: 'text', class: 'cbi-input-text', placeholder: 'Nội dung tin nhắn...', style: 'width: 100%; margin-bottom: 10px; height: 38px; border-radius: 6px;' });

        var sendSmsBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            style: 'font-weight: 750; font-size: 13px; padding: 7px 18px; border-radius: 6px;',
            click: function() {
                var tgt = smsTargetInput.value.trim();
                var msg = smsMsgInput.value.trim();
                if (!tgt || !msg) { alert('Vui lòng nhập người nhận và nội dung!'); return; }
                sendSmsBtn.disabled = true;
                sendSmsBtn.textContent = '⏳ Đang gửi...';
                callSendSMS(tgt, msg).then(function(res) {
                    sendSmsBtn.disabled = false;
                    sendSmsBtn.textContent = '📨 Gửi Tin Nhắn';
                    if (res && res.success) {
                        ui.addNotification(null, E('p', ['✅ ' + (res.message || ('Đã gửi tin nhắn đến ' + tgt))]), 'info');
                        smsMsgInput.value = '';
                    } else {
                        ui.addNotification(null, E('p', ['❌ ' + ((res && res.message) || 'Gửi tin nhắn thất bại!')]), 'error');
                    }
                }).catch(function(err) {
                    sendSmsBtn.disabled = false;
                    sendSmsBtn.textContent = '📨 Gửi Tin Nhắn';
                    ui.addNotification(null, E('p', ['❌ Lỗi gửi tin: ' + err]), 'error');
                });
            }
        }, '📨 Gửi Tin Nhắn');

        var quickPresets = E('div', { style: 'display: flex; gap: 6px; margin-bottom: 10px; flex-wrap: wrap;' }, [
            E('button', { class: 'btn', style: 'font-size: 11.5px; padding: 3px 8px; font-weight: 700; background: #eff6ff; color: #1d4ed8; border: 1px solid #bfdbfe; cursor: pointer; border-radius: 6px;', click: function() { smsTargetInput.value = '191'; smsMsgInput.value = 'KTTK'; } }, '⚡ Viettel KTTK'),
            E('button', { class: 'btn', style: 'font-size: 11.5px; padding: 3px 8px; font-weight: 700; background: #eff6ff; color: #0284c7; border: 1px solid #bae6fd; cursor: pointer; border-radius: 6px;', click: function() { smsTargetInput.value = '888'; smsMsgInput.value = 'DATA'; } }, '⚡ Vina DATA'),
            E('button', { class: 'btn', style: 'font-size: 11.5px; padding: 3px 8px; font-weight: 700; background: #fefce8; color: #a16207; border: 1px solid #fef08a; cursor: pointer; border-radius: 6px;', click: function() { smsTargetInput.value = '999'; smsMsgInput.value = 'KT DATA'; } }, '⚡ Mobi DATA'),
            E('button', { class: 'btn', style: 'font-size: 11.5px; padding: 3px 8px; font-weight: 700; background: #fdf2f8; color: #be185d; border: 1px solid #fbcfe8; cursor: pointer; border-radius: 6px;', click: function() { smsTargetInput.value = '123'; smsMsgInput.value = 'KT'; } }, '⚡ VNM KT'),
            E('button', { class: 'btn', style: 'font-size: 11.5px; padding: 3px 8px; font-weight: 700; background: #f0fdf4; color: #15803d; border: 1px solid #bbf7d0; cursor: pointer; border-radius: 6px;', click: function() { smsTargetInput.value = '559'; smsMsgInput.value = 'DATA'; } }, '⚡ Wintel DATA')
        ]);

        var fastCheckDataBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-weight: 750; font-size: 13px; padding: 7px 18px; border-radius: 6px; background: #ffffff; color: #1e293b; border: 1.5px solid #cbd5e1; margin-left: 8px;',
            click: function() {
                var scanCtx = syncInboxIdentity.beginNonDeleteScan();
                var reqGen = scanCtx.reqGen;
                fastCheckDataBtn.disabled = true;
                fastCheckDataBtn.textContent = '⏳ Đang gửi tra cước...';
                inboxContainer.innerHTML = '<div style="padding: 20px; text-align: center; color: #2563eb; font-weight: 700;">⏳ Đang gửi tra cước data & đọc tin phản hồi tự động...</div>';
                callCheckDataBalance().then(function(res) {
                    if (!syncInboxIdentity.isRequestCurrent(reqGen)) {
                        var staleNeedRef = syncInboxIdentity.endNonDeleteScan(scanCtx);
                        fastCheckDataBtn.disabled = false;
                        fastCheckDataBtn.textContent = '🔍 Kiểm Tra Data Nhanh (Tự Động Đọc Tin)';
                        if (staleNeedRef) syncInboxIdentity.triggerPostDeleteRefresh();
                        return;
                    }
                    if (res && res.success === false) {
                        var failNeedRef = syncInboxIdentity.endNonDeleteScan(scanCtx);
                        fastCheckDataBtn.disabled = false;
                        fastCheckDataBtn.textContent = '🔍 Kiểm Tra Data Nhanh (Tự Động Đọc Tin)';
                        var errMsg = res.message || 'Gửi lệnh tra cước thất bại!';
                        inboxContainer.innerHTML = '';
                        inboxContainer.appendChild(E('div', { style: 'padding: 16px; color: #b91c1c; font-weight: 700;' }, ['❌ ' + errMsg]));
                        ui.addNotification(null, E('p', ['❌ ' + errMsg]), 'error');
                        if (failNeedRef) syncInboxIdentity.triggerPostDeleteRefresh();
                        return;
                    }
                    var waitMs = (res && typeof res.wait_ms === 'number' && res.wait_ms > 0) ? res.wait_ms : 0;
                    ui.addNotification(null, E('p', ['📨 Đã gửi lệnh tra cước tới tổng đài ' + ((res && res.dst) || '') + ' (' + ((res && res.carrier) || '') + ')' + (waitMs > 0 ? ', đang chờ ' + Math.round(waitMs / 1000) + 's đọc tin...' : ', đang làm mới hộp thư...')]), 'info');
                    var doFetchBalanceReply = function() {
                        if (!syncInboxIdentity.isRequestCurrent(reqGen) || !inboxContainer || !inboxContainer.isConnected) {
                            var lateNeedRef = syncInboxIdentity.endNonDeleteScan(scanCtx);
                            fastCheckDataBtn.disabled = false;
                            fastCheckDataBtn.textContent = '🔍 Kiểm Tra Data Nhanh (Tự Động Đọc Tin)';
                            if (lateNeedRef) syncInboxIdentity.triggerPostDeleteRefresh();
                            return;
                        }
                        callFetchSMS().then(function(rep) {
                            var needPostRef = syncInboxIdentity.endNonDeleteScan(scanCtx);
                            fastCheckDataBtn.disabled = false;
                            fastCheckDataBtn.textContent = '🔍 Kiểm Tra Data Nhanh (Tự Động Đọc Tin)';
                            if (!syncInboxIdentity.isRequestCurrent(reqGen)) {
                                if (needPostRef) syncInboxIdentity.triggerPostDeleteRefresh();
                                return;
                            }
                            if (!rep || rep.success === false) {
                                ui.addNotification(null, E('p', ['⚠️ Đã gửi lệnh tra cước nhưng làm mới hộp thư thất bại: ' + ((rep && rep.message) || 'modem bận')]), 'warning');
                                if (needPostRef) syncInboxIdentity.triggerPostDeleteRefresh();
                                return;
                            }
                            var nextMid = (rep && typeof rep.modem_id === 'string') ? rep.modem_id : '';
                            var nextPayload = (rep && rep.inbox_data && rep.inbox_data.version === 2) ? rep.inbox_data : ((rep && rep.inbox) || '');
                            syncInboxIdentity(nextPayload, nextMid, (ctx && typeof ctx.getActivePort === 'function') ? ctx.getActivePort() : activePort, rep, scanCtx.commitSeq);
                            inboxContainer.innerHTML = '';
                            parseAndRenderSMS(nextPayload, inboxModemId, syncInboxIdentity).forEach(function(n) { inboxContainer.appendChild(n); });
                            if (needPostRef) syncInboxIdentity.triggerPostDeleteRefresh();
                        }).catch(function(e2) {
                            var needPostRef = syncInboxIdentity.endNonDeleteScan(scanCtx);
                            fastCheckDataBtn.disabled = false;
                            fastCheckDataBtn.textContent = '🔍 Kiểm Tra Data Nhanh (Tự Động Đọc Tin)';
                            if (!syncInboxIdentity.isRequestCurrent(reqGen)) {
                                if (needPostRef) syncInboxIdentity.triggerPostDeleteRefresh();
                                return;
                            }
                            inboxContainer.innerHTML = '';
                            inboxContainer.appendChild(E('div', { style: 'padding: 16px; color: #b45309; font-weight: 700;' }, ['⚠️ Đã gửi lệnh tra cước nhưng đọc hộp thư gặp lỗi: ' + e2]));
                            if (needPostRef) syncInboxIdentity.triggerPostDeleteRefresh();
                        });
                    };
                    if (waitMs > 0) {
                        setTimeout(doFetchBalanceReply, waitMs);
                    } else {
                        doFetchBalanceReply();
                    }
                }).catch(function(err) {
                    var needPostRef = syncInboxIdentity.endNonDeleteScan(scanCtx);
                    fastCheckDataBtn.disabled = false;
                    fastCheckDataBtn.textContent = '🔍 Kiểm Tra Data Nhanh (Tự Động Đọc Tin)';
                    if (!syncInboxIdentity.isRequestCurrent(reqGen)) {
                        if (needPostRef) syncInboxIdentity.triggerPostDeleteRefresh();
                        return;
                    }
                    ui.addNotification(null, E('p', ['❌ Lỗi tra cứu: ' + err]), 'error');
                    if (needPostRef) syncInboxIdentity.triggerPostDeleteRefresh();
                });
            }
        }, '🔍 Kiểm Tra Data Nhanh (Tự Động Đọc Tin)');

        var simTabChildren = [
            E('h3', { style: 'margin-top: 0; font-size: 18px; font-weight: 800; color: #1e293b; border-bottom: 1px solid #f1f5f9; padding-bottom: 10px;' }, isWhitelisted ? '📬 Quản Lý SIM & Hộp Thư SMS (Router & SIM)' : '📬 Hộp Thư Tin Nhắn SMS (Router & SIM)')
        ];

        /* ==============================================================================
           === LOCKED: VERIFIED BY DOANDUY - DO NOT MODIFY ===
           BẢO MẬT TUYỆT ĐỐI THEO CHỈ THỊ ANH DUY (DOANDUY):
           Chỉ khi SIM nằm trong danh mục mặc định thì mới hiển thị Thông Tin SIM & Thiết Bị
           và Lịch Hẹn Giờ SMS. Nếu SIM ngoài danh mục: ẨN 100% KHỎI DOM (ZERO LEAK)!
           ============================================================================== */
        if (isWhitelisted) {
            if (simIccidSection) simTabChildren.push(simIccidSection);
            if (scheduleSectionNode) simTabChildren.push(scheduleSectionNode);
        }

        var simTabStatusCard = E('div', { style: 'background: #f8fafc; border: 1px solid #e2e8f0; border-radius: 8px; padding: 14px; margin-bottom: 16px; display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 10px;' }, [
                E('div', {}, [
                    E('span', { style: 'font-weight: 700; color: #475569; font-size: 13px;' }, '📱 Trạng thái SIM: '),
                    E('span', { style: 'font-weight: 800; color: ' + (hasPhysicalSim ? '#15803d' : '#475569') + '; font-size: 14px;' }, [isWhitelisted ? (smsRes.sim_info || 'SIM Viettel (Hoạt động)') : (hasPhysicalSim ? (smsRes.sim_info || 'SIM Di Động (Đang hoạt động)') : 'Chưa gắn SIM / Chưa phát hiện')]),
                    portBadgeSub
                ]),
                E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap;' }, [
                    E('button', {
                        class: 'btn cbi-button',
                        style: 'font-weight: 700; font-size: 12px; padding: 6px 10px; border-radius: 6px; border: 1px solid #cbd5e1; background: ' + (smsRes.sms_tg_mirror ? '#ecfdf5' : '#f8fafc') + '; color: ' + (smsRes.sms_tg_mirror ? '#065f46' : '#475569') + ';',
                        click: function(ev) {
                            var btn = ev.currentTarget || ev.target;
                            var nextOn = !(btn.dataset.tgOn === '1');
                            callSetSmsTgMirror(nextOn ? '1' : '0').then(function(r) {
                                if (r && r.success) {
                                    var isOn = (r.enabled === 1);
                                    btn.dataset.tgOn = isOn ? '1' : '0';
                                    btn.style.background = isOn ? '#ecfdf5' : '#f8fafc';
                                    btn.style.color = isOn ? '#065f46' : '#475569';
                                    btn.textContent = isOn ? '📩 SMS Nhà Mạng→TG: BẬT' : '📩 SMS Nhà Mạng→TG: TẮT';
                                    ui.addNotification(null, E('p', [r.message || 'Đã cập nhật!']), 'info');
                                } else {
                                    ui.addNotification(null, E('p', ['❌ ' + ((r && r.message) || 'Lỗi lưu!')]), 'error');
                                }
                            }).catch(function(err) {
                                ui.addNotification(null, E('p', ['❌ Lỗi bật/tắt SMS Telegram: ' + String(err && err.message || err)]), 'error');
                            });
                        },
                        'data-tg-on': smsRes.sms_tg_mirror ? '1' : '0'
                    }, smsRes.sms_tg_mirror ? '📩 SMS Nhà Mạng→TG: BẬT' : '📩 SMS Nhà Mạng→TG: TẮT'),
                    E('button', {
                        class: 'btn cbi-button',
                        style: 'font-weight: 700; font-size: 12px; padding: 6px 10px; border-radius: 6px; border: 1px solid ' + (smsRes.pin_halted ? '#fca5a5' : '#cbd5e1') + '; background: ' + (smsRes.pin_halted ? '#fef2f2' : '#fff7ed') + '; color: ' + (smsRes.pin_halted ? '#991b1b' : '#9a3412') + ';',
                        click: function() {
                            callGetSimLockState(smsRes.act_iface || '').then(function(st) {
                                var ls = (st && st.lock_state) || 'UNKNOWN';
                                var inpPin = E('input', { type: 'password', placeholder: 'PIN 4–8 số', class: 'cbi-input-text', style: 'width: 140px;' });
                                var inpPuk = E('input', { type: 'text', placeholder: 'PUK 8 số (nếu cần)', class: 'cbi-input-text', style: 'width: 160px;' });
                                var bodyNodes = [
                                    E('div', { style: 'font-size: 12.5px; margin-bottom: 10px;' }, [
                                        'Trạng thái SIM: ', E('strong', {}, [ls]),
                                        ' • Còn lượt PIN: ', E('strong', {}, [String((st && st.pin_retries) || '?')]),
                                        ' | PUK: ', E('strong', {}, [String((st && st.puk_retries) || '?')])
                                    ])
                                ];
                                if (st && st.pin_halted) {
                                    bodyNodes.push(E('div', { style: 'padding: 8px 10px; border-radius: 6px; background: #fef2f2; color: #991b1b; font-size: 12px; margin-bottom: 10px;' }, '⛔ Tự động nhập PIN đã tạm dừng sau lần sai đầu tiên để bảo vệ chống khóa PUK!'));
                                }
                                if (ls === 'SIM PUK') {
                                    bodyNodes.push(E('div', { style: 'margin-bottom: 8px;' }, [E('label', {}, ['PUK (8 số): ', inpPuk])]));
                                }
                                if (ls !== 'READY' && ls !== 'ABSENT') {
                                    bodyNodes.push(E('div', { style: 'margin-bottom: 10px;' }, [E('label', {}, [(ls === 'SIM PUK' ? 'Mã PIN mới (4–8 số): ' : 'Mã PIN (4–8 số): '), inpPin])]));
                                }
                                var modalBtns = [ E('button', { class: 'btn', click: ui.hideModal }, 'Đóng') ];
                                if (ls !== 'READY' && ls !== 'ABSENT') {
                                    modalBtns.push(E('button', { class: 'btn cbi-button-save', click: function() {
                                        callUnlockSimPinPuk(String(inpPin.value || ''), String(inpPuk.value || ''), (st && st.iface) || smsRes.act_iface || '').then(function(ur) {
                                            ui.hideModal();
                                            ui.addNotification(null, E('p', [(ur && ur.message) || 'Xong!']), (ur && ur.success) ? 'info' : 'error');
                                        }).catch(function(err) {
                                            ui.hideModal();
                                            ui.addNotification(null, E('p', ['❌ Lỗi mở khóa SIM: ' + String(err && err.message || err)]), 'error');
                                        });
                                    } }, '🔓 Mở Khóa SIM'));
                                }
                                bodyNodes.push(E('div', { class: 'right', style: 'display: flex; gap: 8px; justify-content: flex-end;' }, modalBtns));
                                ui.showModal('🔐 Quản Lý PIN / PUK Thẻ SIM', bodyNodes);
                            }).catch(function(err) {
                                ui.addNotification(null, E('p', ['❌ Lỗi đọc trạng thái PIN/PUK: ' + String(err && err.message || err)]), 'error');
                            });
                        }
                    }, smsRes.pin_halted ? '⛔ SIM PIN Bị Chặn' : '🔐 SIM PIN / PUK'),
                    E('button', {
                        class: 'btn cbi-button cbi-button-action',
                        style: 'font-weight: 700; font-size: 12px; padding: 6px 14px; border-radius: 6px;',
                        click: function(ev) {
                            var scanCtx = syncInboxIdentity.beginNonDeleteScan();
                            var reqGen = scanCtx.reqGen;
                            var btn = ev.currentTarget || ev.target;
                            btn.disabled = true;
                            btn.textContent = '⏳ Đang quét...';
                            callFetchSMS().then(function(r) {
                                var needPostRef = syncInboxIdentity.endNonDeleteScan(scanCtx);
                                btn.disabled = false;
                                btn.textContent = '🔄 Quét Lại Tin';
                                if (!syncInboxIdentity.isRequestCurrent(reqGen)) {
                                    if (needPostRef) syncInboxIdentity.triggerPostDeleteRefresh();
                                    return;
                                }
                                if (!r || r.success === false) {
                                    ui.addNotification(null, E('p', ['❌ ' + ((r && r.message) || 'Quét hộp thư SMS thất bại — giữ nguyên danh sách hiện tại!')] ), 'warning');
                                    if (needPostRef) syncInboxIdentity.triggerPostDeleteRefresh();
                                    return;
                                }
                                var nextMid = (typeof r.modem_id === 'string') ? r.modem_id : '';
                                var nextPayload = (r.inbox_data && r.inbox_data.version === 2) ? r.inbox_data : (r.inbox || '');
                                syncInboxIdentity(nextPayload, nextMid, (ctx && typeof ctx.getActivePort === 'function') ? ctx.getActivePort() : activePort, r, scanCtx.commitSeq);
                                inboxContainer.innerHTML = '';
                                parseAndRenderSMS(nextPayload, inboxModemId, syncInboxIdentity).forEach(function(n) { inboxContainer.appendChild(n); });
                                if (needPostRef) syncInboxIdentity.triggerPostDeleteRefresh();
                            }).catch(function(err) {
                                var needPostRef = syncInboxIdentity.endNonDeleteScan(scanCtx);
                                btn.disabled = false;
                                btn.textContent = '🔄 Quét Lại Tin';
                                if (!syncInboxIdentity.isRequestCurrent(reqGen)) {
                                    if (needPostRef) syncInboxIdentity.triggerPostDeleteRefresh();
                                    return;
                                }
                                ui.addNotification(null, E('p', ['❌ Lỗi quét SMS: ' + String(err && err.message || err)]), 'error');
                                if (needPostRef) syncInboxIdentity.triggerPostDeleteRefresh();
                            });
                        }
                    }, '🔄 Quét Lại Tin'),
                    E('button', {
                        class: 'btn cbi-button cbi-button-remove',
                        style: 'font-weight: 700; font-size: 12px; padding: 6px 14px; border-radius: 6px;',
                        click: function(ev) {
                            // Add P2 #8 & R8 #2/#3: Freeze snapshot identity before confirmation & bump request generation when Delete All starts!
                            var delAllBtn = ev.currentTarget || ev.target;
                            var snapGen = inboxSnapshotGen;
                            var snapModemId = inboxModemId;
                            var snapIccid = inboxIccid;
                            var snapImei = inboxImei;
                            var snapTgen = inboxTgen;
                            var snapIserial = inboxIserial;
                            var snapBackend = inboxBackend || 'at';
                            var snapPort = inboxPort || ((ctx && typeof ctx.getActivePort === 'function') ? ctx.getActivePort() : activePort) || '';
                            if (!snapModemId || !snapIccid || !/^[0-9]{15}$/.test(snapImei || '')) {
                                ui.addNotification(null, E('p', ['⚠️ Thiếu danh tính modem/IMEI/SIM (ICCID) của hộp thư đang hiển thị — vui lòng bấm "Quét Lại Tin" trước khi Xóa Tất Cả!']), 'warning');
                                return;
                            }
                            if (!confirm("Xóa toàn bộ tin nhắn trên cả Router và SIM?")) return;
                            if (delAllBtn) delAllBtn.disabled = true;
                            var snapReqGen = syncInboxIdentity.beginDeleteAll();
                            callDeleteAllSMS(snapModemId, snapIccid, snapBackend, snapImei, snapTgen, snapIserial).then(function(r) {
                                syncInboxIdentity.endDeleteAll();
                                if (delAllBtn) delAllBtn.disabled = false;
                                if (!r || r.success !== true) {
                                    ui.addNotification(null, E('p', [String((r && r.message) || '❌ Xóa tin nhắn thất bại!')]), 'danger');
                                    return;
                                }
                                var curPort = inboxPort || ((ctx && typeof ctx.getActivePort === 'function') ? ctx.getActivePort() : activePort) || '';
                                var sameSnapshot = (inboxReqGen === snapReqGen) &&
                                    (inboxSnapshotGen === snapGen) &&
                                    (inboxModemId === snapModemId) &&
                                    (inboxIccid === snapIccid) &&
                                    (inboxImei === snapImei) &&
                                    ((inboxBackend || 'at') === snapBackend) &&
                                    (curPort === snapPort);
                                if (sameSnapshot) {
                                    inboxSnapshotGen += 1;
                                    syncInboxIdentity.clearDeleted();
                                    inboxContainer.innerHTML = '<div style="padding: 20px; text-align: center; color: #475569; font-size: 14px;">📭 Hộp thư trống.</div>';
                                } else if (syncInboxIdentity.isRequestCurrent(snapReqGen)) {
                                    syncInboxIdentity.triggerPostDeleteRefresh();
                                } else {
                                    syncInboxIdentity.triggerPostDeleteRefresh();
                                }
                            }).catch(function(err) {
                                syncInboxIdentity.endDeleteAll();
                                if (delAllBtn) delAllBtn.disabled = false;
                                ui.addNotification(null, E('p', ['❌ Lỗi xóa SMS: ' + String(err && err.message || err)]), 'danger');
                            });
                        }
                    }, '🗑️ Xóa Tất Cả')
                ])
            ]);

            simTabChildren.push(simTabStatusCard);
            simTabChildren.push(E('div', { style: 'margin-bottom: 16px; border: 1px solid #f1f5f9; border-radius: 8px; padding: 14px; background: #fafafa;' }, [
                E('div', { style: 'font-weight: 750; font-size: 13.5px; margin-bottom: 8px; color: #1e293b;' }, '⚡ Gửi Tin Nhắn Nhanh & Tra Cước Data:'),
                quickPresets,
                smsTargetInput,
                smsMsgInput,
                E('div', { style: 'display: flex; gap: 10px;' }, [ sendSmsBtn, fastCheckDataBtn ])
            ]));
            simTabChildren.push(E('div', { style: 'border-top: 1px solid #f1f5f9; padding-top: 12px;' }, [
                E('div', { style: 'font-weight: 800; font-size: 14px; margin-bottom: 6px; color: #1e293b;' }, '📥 Hộp Thư Đến Trực Tiếp:'),
                inboxContainer
            ]));

        var selfView = this;
        var simTabContent = E('div', { class: 'cbi-section', style: 'padding: 20px; background: #ffffff; border-radius: 10px; border: 1px solid #e2e8f0;' }, simTabChildren);
        var retryCount = Number(ctx._simRetryCount || 0);
        var needSimRetry = (!simMgrData || !simMgrData.status || simMgrData.busy === true || simMgrData.status === 'error');
        if (retryCount < 3 && needSimRetry) {
            window.setTimeout(function() {
                if (!simTabContent.isConnected) return;
                callSimGetState().then(function(st) {
                    if (!simTabContent.isConnected) return;
                    if (st && st.status === 'success') {
                        var nextCtx = Object.assign({}, ctx, { simMgrData: st, _simRetried: true, _simRetryCount: retryCount + 1 });
                        var fresh = selfView.renderPane(nextCtx);
                        if (simTabContent.parentNode) simTabContent.parentNode.replaceChild(fresh, simTabContent);
                    } else if (retryCount + 1 < 3) {
                        var nextCtx2 = Object.assign({}, ctx, { simMgrData: st || simMgrData, _simRetryCount: retryCount + 1 });
                        var fresh2 = selfView.renderPane(nextCtx2);
                        if (simTabContent.parentNode) simTabContent.parentNode.replaceChild(fresh2, simTabContent);
                    }
                }).catch(function() {});
            }, 2200);
        }
        return simTabContent;
    }
});
// [/VERIFIED-GOLDEN]
