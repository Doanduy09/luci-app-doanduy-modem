// [VERIFIED-GOLDEN: luci-mod-tab-sentinel-v250 | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
// Scenario 04 (Telegram, AI Sentinel & Remote) — LuCI Tab 3: Kho Key Đa Tài Khoản, Bot, Camera & Tailscale/WAN
'use strict';
'require baseclass';
'require rpc';
'require ui';

var callSetSentinelConfig = rpc.declare({ object: 'doanduy.vault', method: 'save', params: ['expected_revision', 'tg_bot_token', 'tg_admin_id', 'tg_owner_name', 'emergency_phone', 'gemini_api_key', 'tailscale_auth_key', 'cloud_remote', 'telegram_bots', 'gemini_keys', 'tailscale_keys', 'cameras', 'nas_targets'] });
var callLoadVaultKeys     = rpc.declare({ object: 'doanduy.vault', method: 'get', expect: { } });
var callScanCameras       = rpc.declare({ object: 'doanduy.vault', method: 'scanCameras', expect: { } });
var callScanNas           = rpc.declare({ object: 'doanduy.vault', method: 'scanNas', expect: { } });
var callTestNas           = rpc.declare({ object: 'doanduy.vault', method: 'testNas', params: ['uri', 'auth', 'nas_id'], expect: { } });
var callTestTelegram      = rpc.declare({ object: 'doanduy.vault', method: 'testTelegram', params: ['token', 'chat_id', 'name', 'bot_id'], expect: { } });
var callRemoteStatus      = rpc.declare({ object: 'doanduy.remote', method: 'status', expect: { } });
var callTailscaleUp       = rpc.declare({ object: 'doanduy.remote', method: 'tailscaleUp', params: ['authkey', 'enable_funnel'], expect: { } });
var callTailscaleDown     = rpc.declare({ object: 'doanduy.remote', method: 'tailscaleDown', expect: { } });
var callToggleWanPort     = rpc.declare({ object: 'doanduy.remote', method: 'toggleWanPort', params: ['service', 'enable', 'port'], expect: { } });
var callStartTunnel       = rpc.declare({ object: 'doanduy.remote', method: 'startTunnel', params: ['duration'], expect: { } });
var callStopTunnel        = rpc.declare({ object: 'doanduy.remote', method: 'stopTunnel', expect: { } });

return baseclass.extend({
    renderPane: function(ctx) {
        var sentinelConfig = ctx.sentinelConfig || {};
        var remoteState = ctx.remoteState || {};
        function isCompleteVaultSnapshot(cfg) {
            return !!(cfg && cfg.success === true && cfg.complete_snapshot === true && !cfg.vault_corrupt && cfg.code !== 'vault_corrupt' && Array.isArray(cfg.cameras) && typeof cfg.revision === 'number' && Math.floor(cfg.revision) === cfg.revision && cfg.revision >= 1);
        }
        var vaultCorrupt = !!(sentinelConfig && (sentinelConfig.vault_corrupt === true || sentinelConfig.code === 'vault_corrupt'));
        var vaultLoaded = isCompleteVaultSnapshot(sentinelConfig);
        var vaultRevision = vaultLoaded ? sentinelConfig.revision : 0;
        var saveSeq = 0;
        var editGen = 0;
        function markEdited() { editGen++; }
        var camerasDirty = false;
        var nasDirty = false;

        // ---------------- TAB 3: TELEGRAM BOT, AI SENTINEL, MULTI-KEY VAULT & REMOTE ACCESS ----------------
        var teleOwnerInput = E('input', { type: 'text', class: 'cbi-input-text', value: sentinelConfig.tg_owner_name || 'Anh Duy', placeholder: 'Tên chủ sở hữu (vd: Anh Duy)', style: 'width: 100%; height: 38px; font-weight: 700; border-radius: 6px; margin-bottom: 10px;' });
        var emgPhoneInput = E('input', { type: 'text', class: 'cbi-input-text', value: sentinelConfig.emergency_phone || '', placeholder: 'SĐT khẩn cấp gọi/nhắn tin báo động (vd: 0912345678)', style: 'width: 100%; height: 38px; font-weight: 700; border-radius: 6px; margin-bottom: 10px;' });
        var cloudRemoteInput = E('input', { type: 'text', class: 'cbi-input-text', value: sentinelConfig.cloud_remote || '', placeholder: 'Tên Remote Cloud Rclone (vd: gdrive, onedrive)', style: 'width: 100%; height: 38px; font-weight: 700; border-radius: 6px; margin-bottom: 10px;' });
        teleOwnerInput.addEventListener('input', markEdited);
        emgPhoneInput.addEventListener('input', markEdited);
        cloudRemoteInput.addEventListener('input', markEdited);

        function createMultiKeyManager(opts) {
            function normKeyItem(x, i) {
                return {
                    id: (x && x.id) ? String(x.id) : '',
                    label: (x && x.label) || '',
                    key: (x && x.key) || '',
                    has_key: !!(x && (x.has_key || (x.key && String(x.key).trim() !== ''))),
                    key_hint: (x && x.key_hint) || '',
                    saved_idx: (x && typeof x.saved_idx === 'number') ? x.saved_idx : i
                };
            }
            var items = (Array.isArray(opts.initial) && opts.initial.length > 0)
                ? opts.initial.map(normKeyItem)
                : ((opts.fallbackKey || opts.fallbackHasKey)
                    ? [{ id: opts.legacyId || '', label: opts.defaultPrefix + ' #1', key: opts.fallbackKey || '', has_key: true, key_hint: opts.fallbackHint || '', saved_idx: 0 }]
                    : [{ id: '', label: opts.defaultPrefix + ' #1', key: '', has_key: false, key_hint: '', saved_idx: -1 }]);
            var box = E('div', { style: 'display: flex; flex-direction: column; gap: 10px; margin-bottom: 12px;' });

            function redraw() {
                box.innerHTML = '';
                items.forEach(function(item, idx) {
                    var lblInput = E('input', {
                        type: 'text',
                        class: 'cbi-input-text',
                        value: item.label || (opts.defaultPrefix + ' #' + (idx + 1)),
                        placeholder: opts.labelPlaceholder,
                        style: 'width: 210px; height: 38px; font-weight: 750; border-radius: 6px; font-size: 13px;'
                    });
                    lblInput.addEventListener('input', function() {
                        markEdited();
                        items[idx].label = lblInput.value.trim();
                        if (opts.onChange) opts.onChange();
                    });

                    var keyPlaceholder = (item.has_key && !item.key)
                        ? ('🔒 Đã lưu (' + (item.key_hint || '****') + ') — để trống để giữ nguyên')
                        : opts.keyPlaceholder;
                    var keyInput = E('input', {
                        type: 'password',
                        class: 'cbi-input-text',
                        value: item.key || '',
                        placeholder: keyPlaceholder,
                        style: 'flex: 1; min-width: 220px; height: 38px; font-weight: 700; font-family: monospace; border-radius: 6px; font-size: 12.5px;'
                    });
                    keyInput.addEventListener('input', function() {
                        markEdited();
                        items[idx].key = keyInput.value.trim();
                        if (opts.onChange) opts.onChange();
                    });

                    var toggleVisBtn = E('button', {
                        class: 'btn cbi-button',
                        style: 'font-size: 12px; font-weight: 700; padding: 6px 10px; border-radius: 6px; background: #f8fafc; border: 1px solid #cbd5e1; cursor: pointer;',
                        click: function() {
                            keyInput.type = (keyInput.type === 'password') ? 'text' : 'password';
                        }
                    }, '👁️');

                    var delBtn = E('button', {
                        class: 'btn cbi-button',
                        style: 'font-size: 12px; font-weight: 750; padding: 6px 12px; border-radius: 6px; background: #fee2e2; color: #b91c1c; border: 1px solid #fca5a5; cursor: pointer;',
                        click: function() {
                            markEdited();
                            if (items.length <= 1) {
                                items[0] = { id: '', label: opts.defaultPrefix + ' #1', key: '', has_key: false, key_hint: '', saved_idx: -1 };
                            } else {
                                items.splice(idx, 1);
                            }
                            redraw();
                            if (opts.onChange) opts.onChange();
                        }
                    }, '🗑️ Xóa');

                    box.appendChild(E('div', { style: 'display: flex; align-items: center; gap: 8px; background: #ffffff; padding: 10px 12px; border-radius: 8px; border: 1px solid #e2e8f0; flex-wrap: wrap;' }, [
                        E('span', { style: 'font-weight: 750; font-size: 13px; color: #1e293b; min-width: 90px;' }, [opts.icon + ' #' + (idx + 1) + ':']),
                        lblInput,
                        keyInput,
                        toggleVisBtn,
                        delBtn
                    ]));
                });
            }
            redraw();

            var addBtn = E('button', {
                class: 'btn cbi-button',
                style: 'font-size: 12.5px; font-weight: 750; padding: 7px 16px; border-radius: 6px; background: #eff6ff; color: #1d4ed8; border: 1.5px solid #93c5fd; cursor: pointer; display: inline-flex; align-items: center; gap: 6px;',
                click: function() {
                    markEdited();
                    items.push({ id: '', label: opts.defaultPrefix + ' #' + (items.length + 1), key: '', has_key: false, key_hint: '', saved_idx: -1 });
                    redraw();
                    if (opts.onChange) opts.onChange();
                }
            }, opts.addLabel);

            return {
                getItems: function() { return items; },
                setItems: function(arr, fb, fbHas, fbHint) {
                    if (Array.isArray(arr) && arr.length > 0) {
                        items = arr.map(normKeyItem);
                    } else if (fb || fbHas) {
                        items = [{ id: opts.legacyId || '', label: opts.defaultPrefix + ' #1', key: fb || '', has_key: true, key_hint: fbHint || '', saved_idx: 0 }];
                    } else {
                        items = [{ id: '', label: opts.defaultPrefix + ' #1', key: '', has_key: false, key_hint: '', saved_idx: -1 }];
                    }
                    redraw();
                },
                section: E('div', { style: 'border: 1px solid #f1f5f9; border-radius: 8px; padding: 16px; background: #fafafa; margin-bottom: 16px;' }, [
                    E('div', { style: 'display: flex; justify-content: space-between; align-items: center; margin-bottom: 10px; border-bottom: 1px solid #e2e8f0; padding-bottom: 6px; flex-wrap: wrap; gap: 8px;' }, [
                        E('div', { style: 'font-weight: 800; font-size: 14.5px; color: #0f172a;' }, opts.title),
                        addBtn
                    ]),
                    E('div', { style: 'font-size: 12px; color: #64748b; margin-bottom: 10px;' }, opts.hint),
                    box
                ])
            };
        }

        // Quản Lý NAS Lưu Trữ (Có Dây USB/eMMC/ADB & Không Dây Điện Thoại Cũ Wi-Fi / WebDAV)
        var nasList = Array.isArray(sentinelConfig.nas_targets)
            ? sentinelConfig.nas_targets.map(function(n, idx) {
                return {
                    id: n.id || ('nas_' + (idx + 1)),
                    name: n.name || ('NAS #' + (idx + 1)),
                    mode: n.mode || 'wired',
                    uri: n.uri || '',
                    _orig_uri: n.uri || '',
                    uri_redacted: !!n.uri_redacted,
                    _uri_edited: false,
                    auth: n.auth || '',
                    has_auth: !!(n.has_auth || (n.auth && String(n.auth).trim() !== '')),
                    auth_hint: n.auth_hint || ''
                };
            })
            : [];
        var nasSelectRefs = [];

        function syncNasSelectOptions() {
            nasSelectRefs.forEach(function(ref) {
                var sel = ref.sel;
                var curId = ref.getNasId();
                var curUri = ref.getUri();
                sel.innerHTML = '';
                sel.appendChild(E('option', { value: '' }, '-- Chọn NAS đã lưu (hoặc tự gõ) --'));
                var matchedId = '';
                var legacyUriMatches = [];
                nasList.forEach(function(n, i) {
                    if (!(n.uri || '').trim()) return;
                    var nid = n.id || ('nas_' + (i + 1));
                    var modeTag = (n.mode === 'wifi_phone') ? '📶 ' : ((n.mode === 'adb') ? '📱 ' : ((n.mode === 'webdav') ? '🌐 ' : ((n.mode === 'rclone') ? '☁️ ' : '🔌 ')));
                    sel.appendChild(E('option', { value: nid }, [modeTag + (n.name || ('NAS #' + (i + 1)))]));
                    if (curId && nid === curId) matchedId = nid;
                    else if (!curId && curUri && (n.uri || '').trim() === curUri) legacyUriMatches.push(nid);
                });
                // Auto-select legacy URI-only camera ONLY when the matching NAS row is unambiguous!
                if (!matchedId && !curId && legacyUriMatches.length === 1) matchedId = legacyUriMatches[0];
                sel.value = matchedId;
                if (matchedId) {
                    var mn = nasList.find(function(n) { return n.id === matchedId; });
                    if (mn && ref.syncBoundUri) ref.syncBoundUri(mn.uri || '');
                }
            });
        }

        var nasScanBox = E('div', { style: 'display: none; background: #f0fdf4; border: 1px solid #86efac; border-radius: 8px; padding: 10px 12px; margin-bottom: 12px;' });
        var nasListContainer = E('div', { style: 'display: flex; flex-direction: column; gap: 10px; margin-bottom: 12px;' });

        function renderNasList() {
            nasListContainer.innerHTML = '';
            if (nasList.length === 0) {
                nasListContainer.appendChild(E('div', { style: 'font-size: 12.5px; color: #64748b; padding: 8px 10px; background: #ffffff; border-radius: 6px; border: 1px dashed #cbd5e1;' }, 'Chưa thêm NAS nào. Bấm "🔍 Tự Quét NAS (Có Dây & Wi-Fi)" hoặc bấm thêm NAS có dây / điện thoại cũ Wi-Fi ở trên.'));
                syncNasSelectOptions();
                return;
            }
            nasList.forEach(function(nas, idx) {
                var modeSel = E('select', { class: 'cbi-input-select', style: 'width: 195px; height: 36px; font-weight: 700; border-radius: 6px; font-size: 12.5px;' }, [
                    E('option', { value: 'wired' }, '🔌 Có dây (USB / eMMC)'),
                    E('option', { value: 'wifi_phone' }, '📶 Điện thoại cũ Wi-Fi (FTP)'),
                    E('option', { value: 'webdav' }, '🌐 NAS WebDAV (HTTP)'),
                    E('option', { value: 'adb' }, '📱 Điện thoại USB (ADB)'),
                    E('option', { value: 'rclone' }, '☁️ Rclone Remote')
                ]);
                modeSel.value = nas.mode || 'wired';

                var nameIn = E('input', {
                    type: 'text', class: 'cbi-input-text',
                    value: nas.name || ('NAS #' + (idx + 1)),
                    placeholder: 'Tên gợi nhớ (vd: USB 128GB, ĐT Cũ Phòng Khách)',
                    style: 'width: 190px; height: 36px; font-weight: 750; border-radius: 6px; font-size: 12.5px;'
                });
                nameIn.addEventListener('input', function() { markEdited(); nasDirty = true; nasList[idx].name = nameIn.value.trim(); syncNasSelectOptions(); });

                function placeholderForMode(m) {
                    if (m === 'wifi_phone') return 'ftp://192.168.1.x:2121/CCTV';
                    if (m === 'webdav') return 'http://192.168.1.x:8080/CCTV';
                    if (m === 'adb') return 'adb://SERIAL/sdcard/CCTV (hoặc adb://auto/sdcard/CCTV)';
                    if (m === 'rclone') return 'gdrive:CCTV (tên remote Rclone)';
                    return '/mnt/mmcblk0p27/NAS_BACKUP/CCTV (hoặc /mnt/sda1/CCTV)';
                }

                var uriIn = E('input', {
                    type: 'text', class: 'cbi-input-text',
                    value: nas.uri || '',
                    placeholder: placeholderForMode(nas.mode),
                    style: 'flex: 1.5; min-width: 220px; height: 36px; font-weight: 700; font-family: monospace; border-radius: 6px; font-size: 12.5px;'
                });
                uriIn.addEventListener('input', function() {
                    markEdited();
                    nasDirty = true;
                    nasList[idx].uri = uriIn.value.trim();
                    nasList[idx]._uri_edited = (nasList[idx].uri !== (nasList[idx]._orig_uri || '').trim());
                    syncNasSelectOptions();
                });

                modeSel.addEventListener('change', function() {
                    markEdited();
                    nasDirty = true;
                    nasList[idx].mode = modeSel.value;
                    uriIn.placeholder = placeholderForMode(modeSel.value);
                    syncNasSelectOptions();
                });

                var authIn = E('input', {
                    type: 'password', class: 'cbi-input-text',
                    value: nas.auth || '',
                    placeholder: (nas.has_auth && !nas.auth) ? ('🔒 Đã lưu (' + (nas.auth_hint || '****') + ') — trống = giữ') : 'user:pass (FTP/WebDAV, trống nếu không cần)',
                    style: 'width: 170px; height: 36px; font-weight: 700; font-family: monospace; border-radius: 6px; font-size: 12px;'
                });
                authIn.addEventListener('input', function() { markEdited(); nasDirty = true; nasList[idx].auth = authIn.value.trim(); });

                var visBtn = E('button', {
                    class: 'btn cbi-button',
                    style: 'font-size: 12px; padding: 5px 8px; border-radius: 6px; background: #f8fafc; border: 1px solid #cbd5e1; cursor: pointer;',
                    click: function() { authIn.type = (authIn.type === 'password') ? 'text' : 'password'; }
                }, '👁️');

                var testNasBtn = E('button', {
                    class: 'btn cbi-button',
                    style: 'font-size: 11.5px; font-weight: 750; padding: 6px 10px; border-radius: 6px; background: #eff6ff; color: #1d4ed8; border: 1px solid #bfdbfe; cursor: pointer; white-space: nowrap;',
                    click: function(ev) {
                        var u = uriIn.value.trim();
                        var a = authIn.value.trim();
                        if (!u) { ui.addNotification(null, E('p', '⚠️ Nhập đường dẫn NAS trước khi test!'), 'warning'); return; }
                        ev.target.disabled = true;
                        ev.target.textContent = '⏳ Đang test...';
                        callTestNas(u, a, nas.id || '').then(function(r) {
                            ev.target.disabled = false;
                            ev.target.textContent = '⚡ Test Ghi';
                            ui.addNotification(null, E('p', [(r && r.success ? '✅ ' : '❌ ') + ((r && r.message) || 'Xong')]), (r && r.success) ? 'info' : 'error');
                        }).catch(function(err) {
                            ev.target.disabled = false;
                            ev.target.textContent = '⚡ Test Ghi';
                            ui.addNotification(null, E('p', ['❌ Lỗi test NAS: ' + err]), 'error');
                        });
                    }
                }, '⚡ Test Ghi');

                var delNasBtn = E('button', {
                    class: 'btn cbi-button',
                    style: 'font-size: 12px; font-weight: 750; padding: 6px 10px; border-radius: 6px; background: #fee2e2; color: #b91c1c; border: 1px solid #fca5a5; cursor: pointer;',
                    click: function() {
                        markEdited();
                        nasDirty = true;
                        var removedRow = nasList[idx];
                        var removedId = removedRow && removedRow.id;
                        var removedUri = removedRow ? (removedRow.uri || '').trim() : '';
                        var sameUriCount = 0;
                        if (removedUri) {
                            nasList.forEach(function(nr) {
                                if (nr && (nr.uri || '').trim() === removedUri) sameUriCount++;
                            });
                        }
                        var unboundAny = false;
                        nasList.splice(idx, 1);
                        cameraList.forEach(function(c) {
                            var byId = !!(removedId && c.nas_id === removedId);
                            // Unbind legacy URI-only camera ONLY when the deleted row was the unambiguous sole match for that URI!
                            var byLegacyUri = !!(!c.nas_id && removedUri && sameUriCount === 1 && (c.nas_path || '').trim() === removedUri);
                            if (byId || byLegacyUri) {
                                c.nas_id = '';
                                c.nas_path = '';
                                camerasDirty = true;
                                unboundAny = true;
                            }
                        });
                        renderNasList();
                        if (unboundAny && typeof renderCameraList === 'function') renderCameraList();
                    }
                }, '🗑️ Xóa');

                nasListContainer.appendChild(E('div', { style: 'display: flex; align-items: center; gap: 8px; flex-wrap: wrap; background: #ffffff; padding: 10px 12px; border-radius: 8px; border: 1px solid #cbd5e1;' }, [
                    modeSel,
                    nameIn,
                    uriIn,
                    authIn,
                    visBtn,
                    testNasBtn,
                    delNasBtn
                ]));
            });
            syncNasSelectOptions();
        }
        renderNasList();

        function addNasItem(mode, name, uri) {
            markEdited();
            nasDirty = true;
            var used = {};
            nasList.forEach(function(n) { if (n.id) used[n.id] = true; });
            var nIdx = 1;
            while (used['nas_' + nIdx]) nIdx++;
            nasList.push({
                id: 'nas_' + nIdx,
                name: name,
                mode: mode,
                uri: uri,
                _orig_uri: uri,
                uri_redacted: false,
                _uri_edited: false,
                auth: '',
                has_auth: false,
                auth_hint: ''
            });
            renderNasList();
        }

        var scanNasBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 12px; font-weight: 750; padding: 6px 12px; border-radius: 6px; background: #ecfdf5; color: #047857; border: 1.5px solid #6ee7b7; cursor: pointer;',
            click: function() {
                scanNasBtn.disabled = true;
                scanNasBtn.textContent = '⏳ Đang quét ổ USB & Wi-Fi...';
                nasScanBox.style.display = 'block';
                nasScanBox.textContent = '🔍 Đang dò ổ USB/eMMC có dây, điện thoại ADB & app FTP/WebDAV trên mạng Wi-Fi...';
                callScanNas().then(function(res) {
                    scanNasBtn.disabled = false;
                    scanNasBtn.textContent = '🔍 Tự Quét NAS (Có Dây & Wi-Fi)';
                    nasScanBox.innerHTML = '';
                    var wired = (res && Array.isArray(res.wired)) ? res.wired : [];
                    var wireless = (res && Array.isArray(res.wireless)) ? res.wireless : [];
                    if (wired.length === 0 && wireless.length === 0) {
                        nasScanBox.appendChild(E('div', { style: 'font-size: 12.5px; font-weight: 700; color: #92400e;' }, '⚠️ Chưa thấy ổ USB hoặc thiết bị mở FTP/WebDAV trong LAN. Nếu dùng điện thoại cũ qua Wi-Fi, hãy bật app "WiFi FTP Server" (port 2121) trên điện thoại rồi quét lại!'));
                        return;
                    }
                    nasScanBox.appendChild(E('div', { style: 'font-weight: 800; font-size: 13px; color: #065f46; margin-bottom: 8px;' }, '✅ Kết quả tìm thấy (' + wired.length + ' Có dây • ' + wireless.length + ' Wi-Fi/LAN):'));
                    var listEl = E('div', { style: 'display: flex; flex-direction: column; gap: 6px;' });
                    wired.forEach(function(w) {
                        var lbl = '🔌 ' + (w.name || w.mount) + (w.avail ? (' • Trống ' + w.avail + '/' + w.total) : '') + ' -> ' + w.uri;
                        var sp = E('span', { style: 'font-size: 12px; font-weight: 700; font-family: monospace; color: #0f172a;' });
                        sp.textContent = lbl;
                        var exists = nasList.some(function(n) { return (n.uri || '').trim() === w.uri; });
                        var addB = E('button', {
                            class: 'btn cbi-button',
                            style: 'font-size: 11.5px; font-weight: 750; padding: 4px 10px; border-radius: 6px; cursor: pointer; background: ' + (exists ? '#f1f5f9' : '#dcfce7') + '; color: ' + (exists ? '#334155' : '#166534') + '; border: 1px solid #86efac;',
                            click: function() {
                                if (!exists) addNasItem(w.kind === 'adb' ? 'adb' : 'wired', w.name || w.mount, w.uri);
                                ui.addNotification(null, E('p', ['✅ Đã thêm NAS có dây: ' + w.uri]), 'info');
                            }
                        }, exists ? '✅ Đã có' : '➕ Thêm NAS Có Dây');
                        listEl.appendChild(E('div', { style: 'display:flex;align-items:center;justify-content:space-between;gap:8px;background:#ffffff;padding:6px 10px;border-radius:6px;border:1px solid #bbf7d0;flex-wrap:wrap;' }, [sp, addB]));
                    });
                    wireless.forEach(function(wl) {
                        var isSmbOnly = (wl.mode === 'smb_only' || !(wl.uri || '').trim());
                        var lbl = (wl.kind_label || '📶 Wi-Fi NAS') + ' • ' + wl.ip + ' (Port ' + (wl.ports || []).join(',') + ')' + (wl.hostname ? (' • ' + wl.hostname) : '') + (isSmbOnly ? '' : (' -> ' + wl.uri));
                        var sp = E('span', { style: 'font-size: 12px; font-weight: 700; font-family: monospace; color: #0f172a;' });
                        sp.textContent = lbl;
                        if (isSmbOnly) {
                            var infoTag = E('span', { style: 'font-size: 11.5px; font-weight: 700; color: #92400e; background: #fef3c7; padding: 4px 9px; border-radius: 6px; border: 1px solid #fcd34d;' }, 'ℹ️ Cần bật FTP/WebDAV hoặc Rclone');
                            listEl.appendChild(E('div', { style: 'display:flex;align-items:center;justify-content:space-between;gap:8px;background:#ffffff;padding:6px 10px;border-radius:6px;border:1px solid #fde68a;flex-wrap:wrap;' }, [sp, infoTag]));
                            return;
                        }
                        var exists = nasList.some(function(n) { return (n.uri || '').trim() === wl.uri; });
                        var mMode = (wl.mode === 'webdav') ? 'webdav' : 'wifi_phone';
                        var addB = E('button', {
                            class: 'btn cbi-button',
                            style: 'font-size: 11.5px; font-weight: 750; padding: 4px 10px; border-radius: 6px; cursor: pointer; background: ' + (exists ? '#f1f5f9' : '#eff6ff') + '; color: ' + (exists ? '#334155' : '#1d4ed8') + '; border: 1px solid #93c5fd;',
                            click: function() {
                                if (!exists) addNasItem(mMode, wl.hostname ? ('ĐT/NAS ' + wl.hostname) : ('NAS Wi-Fi ' + wl.ip), wl.uri);
                                ui.addNotification(null, E('p', ['✅ Đã thêm NAS Không Dây: ' + wl.uri + ' (nhớ điền user:pass nếu app yêu cầu)!']), 'info');
                            }
                        }, exists ? '✅ Đã có' : '➕ Thêm NAS Wi-Fi');
                        listEl.appendChild(E('div', { style: 'display:flex;align-items:center;justify-content:space-between;gap:8px;background:#ffffff;padding:6px 10px;border-radius:6px;border:1px solid #bfdbfe;flex-wrap:wrap;' }, [sp, addB]));
                    });
                    nasScanBox.appendChild(listEl);
                }).catch(function(err) {
                    scanNasBtn.disabled = false;
                    scanNasBtn.textContent = '🔍 Tự Quét NAS (Có Dây & Wi-Fi)';
                    nasScanBox.textContent = '❌ Lỗi quét NAS: ' + err;
                });
            }
        }, '🔍 Tự Quét NAS (Có Dây & Wi-Fi)');

        var addWiredNasBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 12px; font-weight: 750; padding: 6px 12px; border-radius: 6px; background: #f8fafc; color: #0f172a; border: 1.5px solid #cbd5e1; cursor: pointer;',
            click: function() { addNasItem('wired', 'Ổ Cứng / USB Có Dây', '/mnt/mmcblk0p27/NAS_BACKUP/CCTV'); }
        }, '🔌➕ Thêm NAS Có Dây');

        var addWifiPhoneNasBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 12px; font-weight: 750; padding: 6px 12px; border-radius: 6px; background: #eff6ff; color: #1d4ed8; border: 1.5px solid #93c5fd; cursor: pointer;',
            click: function() { addNasItem('wifi_phone', 'Điện Thoại Cũ Wi-Fi', 'ftp://192.168.1.150:2121/CCTV'); }
        }, '📱➕ Thêm ĐT Cũ Wi-Fi');

        // Quản Lý Camera IP Sentinel: Tự Nhận Biết LAN/Mesh + Bot Token Telegram (<=45MB Xóa Ngay) + Lưu NAS
        function parseCameraEndpointInput(raw) {
            var v = String(raw || '').trim();
            if (!v) return { isUrl: false, ip: '', port: '', rtsp_url: '' };
            var um = v.match(/^(rtsps?):\/\/(?:[^@\/\s]+@)?(\[[^\]]+\]|[^:\/\s?#]+)(?::([0-9]{1,5}))?/i);
            if (um) {
                return { isUrl: true, ip: um[2], port: um[3] || '', rtsp_url: v };
            }
            var hm = v.match(/^(?:[^@\/\s]+@)?(\[[^\]]+\]|[^:\/\s]+)(?::([0-9]{1,5}))?$/);
            if (hm) {
                return { isUrl: false, ip: hm[1], port: hm[2] || '', rtsp_url: '' };
            }
            return { isUrl: false, ip: v, port: '', rtsp_url: '' };
        }

        function normalizeCamObj(raw, idx) {
            if (raw && typeof raw === 'object') {
                var pStr = (raw.port != null && String(raw.port).trim() !== '') ? String(raw.port).trim() : '';
                if (!pStr && raw.rtsp_url) {
                    var ep = parseCameraEndpointInput(raw.rtsp_url);
                    if (ep.port) pStr = ep.port;
                }
                return {
                    id: raw.id || '',
                    name: raw.name || ('Camera #' + (idx + 1)),
                    ip: raw.ip || '',
                    port: pStr,
                    _orig_port: raw._orig_port !== undefined ? raw._orig_port : pStr,
                    rtsp_url: raw.rtsp_url || '',
                    _orig_rtsp_url: raw._orig_rtsp_url !== undefined ? raw._orig_rtsp_url : (raw.rtsp_url || ''),
                    rtsp_url_redacted: !!raw.rtsp_url_redacted,
                    _rtsp_edited: !!raw._rtsp_edited,
                    auth: raw.auth || '',
                    has_auth: !!(raw.has_auth || (raw.auth && String(raw.auth).trim() !== '')),
                    auth_hint: raw.auth_hint || '',
                    mac: raw.mac || '',
                    _orig_ip: raw._orig_ip !== undefined ? raw._orig_ip : (raw.ip || ''),
                    _orig_mac: raw._orig_mac !== undefined ? raw._orig_mac : (raw.mac || ''),
                    _mac_cleared_note: !!raw._mac_cleared_note,
                    bot_token: raw.bot_token || '',
                    has_bot_token: !!(raw.has_bot_token || (raw.bot_token && String(raw.bot_token).trim() !== '')),
                    bot_token_hint: raw.bot_token_hint || '',
                    chat_id: raw.chat_id || '',
                    nas_path: raw.nas_path || '',
                    _orig_nas_path: raw._orig_nas_path !== undefined ? raw._orig_nas_path : (raw.nas_path || ''),
                    nas_path_redacted: !!raw.nas_path_redacted,
                    _nas_path_edited: !!raw._nas_path_edited,
                    nas_id: raw.nas_id || '',
                    duration: raw.duration || '10',
                    enabled: (raw.enabled === false || raw.enabled === 0 || raw.enabled === '0') ? false : true
                };
            }
            var s = String(raw || '').trim();
            var parsed = parseCameraEndpointInput(s);
            return {
                id: '',
                name: 'Camera #' + (idx + 1),
                ip: parsed.ip,
                port: parsed.port,
                rtsp_url: parsed.rtsp_url,
                auth: '',
                has_auth: false,
                auth_hint: '',
                mac: '',
                _orig_ip: parsed.ip,
                _orig_mac: '',
                _mac_cleared_note: false,
                bot_token: '',
                has_bot_token: false,
                bot_token_hint: '',
                chat_id: '',
                nas_path: '',
                nas_id: '',
                duration: '10',
                enabled: true
            };
        }

        // Fresh Vault must NOT inject a fake 192.168.1.100 camera into the editable model!
        var cameraList = [];
        if (sentinelConfig.cameras && Array.isArray(sentinelConfig.cameras) && sentinelConfig.cameras.length > 0) {
            cameraList = sentinelConfig.cameras.map(normalizeCamObj);
        } else {
            if (sentinelConfig.cam1_rtsp) cameraList.push(normalizeCamObj(sentinelConfig.cam1_rtsp, cameraList.length));
            if (sentinelConfig.cam2_rtsp) cameraList.push(normalizeCamObj(sentinelConfig.cam2_rtsp, cameraList.length));
            if (sentinelConfig.cam_cong_rtsp) cameraList.push(normalizeCamObj(sentinelConfig.cam_cong_rtsp, cameraList.length));
        }

        var scanResultBox = E('div', { style: 'display: none; background: #eff6ff; border: 1px solid #bfdbfe; border-radius: 8px; padding: 10px 12px; margin-bottom: 12px;' });
        var cameraListContainer = E('div', { style: 'display: flex; flex-direction: column; gap: 10px; margin-bottom: 12px;' });

        function renderCameraList() {
            cameraListContainer.innerHTML = '';
            nasSelectRefs = [];
            if (cameraList.length === 0) {
                cameraListContainer.appendChild(E('div', {
                    style: 'font-size: 12.5px; color: #64748b; padding: 12px 14px; background: #ffffff; border-radius: 8px; border: 1.5px dashed #cbd5e1;'
                }, '📹 Chưa cấu hình Camera IP nào. Bấm "🔍 Tự Nhận Biết Camera" hoặc "➕ Thêm Camera IP Mới" để thêm — lưu các Key khác sẽ không tự tạo camera mẫu.'));
                syncNasSelectOptions();
                return;
            }
            cameraList.forEach(function(cam, idx) {
                var enChk = E('input', { type: 'checkbox', checked: cam.enabled !== false, style: 'width: 16px; height: 16px; cursor: pointer;' });
                enChk.addEventListener('change', function() { markEdited(); camerasDirty = true; cameraList[idx].enabled = enChk.checked; });

                var nameInput = E('input', {
                    type: 'text',
                    class: 'cbi-input-text',
                    value: cam.name || ('Camera #' + (idx + 1)),
                    placeholder: 'Tên Camera (vd: Cổng, Sảnh)',
                    style: 'width: 170px; height: 36px; font-weight: 750; border-radius: 6px; font-size: 13px;'
                });
                nameInput.addEventListener('input', function() { markEdited(); camerasDirty = true; cameraList[idx].name = nameInput.value.trim(); });

                var addrVal = cam.ip
                    ? ((cam.port && String(cam.port) !== '554' && cam.ip.indexOf(':') === -1) ? (cam.ip + ':' + cam.port) : cam.ip)
                    : (cam.rtsp_url || '');
                var macNoteSpan = E('span', {
                    style: 'font-size: 11px; color: #b45309; font-weight: 600;' + (cam._mac_cleared_note ? '' : ' display: none;')
                }, ' • Đã gỡ MAC cũ do đổi IP');
                var targetInput = E('input', {
                    type: 'text',
                    class: 'cbi-input-text',
                    value: addrVal,
                    placeholder: 'IP Camera (vd: 192.168.1.100 hoặc 192.168.1.100:8554) hoặc rtsp(s)://...',
                    style: 'flex: 2; min-width: 190px; height: 36px; font-weight: 700; font-family: monospace; border-radius: 6px; font-size: 12.5px;'
                });
                targetInput.addEventListener('input', function() {
                    markEdited();
                    camerasDirty = true;
                    var v = targetInput.value.trim();
                    var prevHost = (cameraList[idx].ip || '').trim().toLowerCase();
                    var prevPort = String(cameraList[idx].port || '').trim();
                    var parsed = parseCameraEndpointInput(v);
                    var newHost = (parsed.ip || '').trim().toLowerCase();
                    if (parsed.isUrl) {
                        cameraList[idx].rtsp_url = parsed.rtsp_url;
                        cameraList[idx].ip = parsed.ip;
                        cameraList[idx].port = parsed.port || '';
                        cameraList[idx]._rtsp_edited = (parsed.rtsp_url !== (cameraList[idx]._orig_rtsp_url || '').trim());
                    } else {
                        cameraList[idx].ip = parsed.ip;
                        cameraList[idx].port = parsed.port || '';
                        // Clear stale RTSP URL whenever operator replaces IP or port so backend never sees conflicting dest!
                        if (newHost !== prevHost || (parsed.port || '') !== prevPort) {
                            cameraList[idx].rtsp_url = '';
                            cameraList[idx]._rtsp_edited = true;
                        }
                    }
                    // Clear stale MAC binding automatically when replacing device address so old MAC is never carried into recorder verification!
                    var origHost = (cameraList[idx]._orig_ip || '').trim().toLowerCase();
                    if (origHost && newHost && newHost !== origHost && cameraList[idx].mac) {
                        cameraList[idx].mac = '';
                        cameraList[idx]._mac_cleared_note = true;
                        macNoteSpan.style.display = 'inline';
                    }
                });

                var authInput = E('input', {
                    type: 'password',
                    class: 'cbi-input-text',
                    value: cam.auth || '',
                    placeholder: (cam.has_auth && !cam.auth) ? ('🔒 Đã lưu (' + (cam.auth_hint || '****') + ') — trống = giữ') : 'user:pass (vd: admin:123456)',
                    style: 'width: 160px; height: 36px; font-weight: 700; font-family: monospace; border-radius: 6px; font-size: 12px;'
                });
                authInput.addEventListener('input', function() { markEdited(); camerasDirty = true; cameraList[idx].auth = authInput.value.trim(); });

                var authVisBtn = E('button', {
                    class: 'btn cbi-button',
                    title: 'Hiện/Ẩn user:pass RTSP',
                    style: 'font-size: 12px; padding: 5px 8px; border-radius: 6px; background: #f8fafc; border: 1px solid #cbd5e1; cursor: pointer;',
                    click: function() { authInput.type = (authInput.type === 'password') ? 'text' : 'password'; }
                }, '👁️');

                var tokInput = E('input', {
                    type: 'password',
                    class: 'cbi-input-text',
                    value: cam.bot_token || '',
                    placeholder: (cam.has_bot_token && !cam.bot_token) ? ('🔒 Bot riêng đã lưu (' + (cam.bot_token_hint || '****') + ') — trống = giữ') : '🤖 Bot Token Telegram (Quay ≤45MB đẩy lên & xóa ngay • trống = Bot Chính)',
                    style: 'flex: 1.2; min-width: 240px; height: 36px; font-weight: 700; font-family: monospace; border-radius: 6px; font-size: 12px;'
                });
                tokInput.addEventListener('input', function() { markEdited(); camerasDirty = true; cameraList[idx].bot_token = tokInput.value.trim(); });

                var tokVisBtn = E('button', {
                    class: 'btn cbi-button',
                    title: 'Hiện/Ẩn Bot Token',
                    style: 'font-size: 12px; padding: 5px 8px; border-radius: 6px; background: #f8fafc; border: 1px solid #cbd5e1; cursor: pointer;',
                    click: function() { tokInput.type = (tokInput.type === 'password') ? 'text' : 'password'; }
                }, '👁️');

                var nasInput = E('input', {
                    type: 'text',
                    class: 'cbi-input-text',
                    value: cam.nas_path || '',
                    placeholder: 'Đường dẫn NAS (vd: /mnt/mmcblk0p27/NAS_BACKUP/CCTV hoặc ftp://IP:2121/CCTV)',
                    style: 'flex: 1; min-width: 190px; height: 36px; font-weight: 700; font-family: monospace; border-radius: 6px; font-size: 12px;'
                });
                var nasQuickSel = E('select', {
                    class: 'cbi-input-select',
                    style: 'width: 185px; height: 36px; font-weight: 700; border-radius: 6px; font-size: 12px;'
                });
                nasQuickSel.addEventListener('change', function() {
                    markEdited();
                    camerasDirty = true;
                    var chosenId = nasQuickSel.value;
                    if (chosenId) {
                        var mn = nasList.find(function(n) { return n.id === chosenId; });
                        cameraList[idx].nas_id = chosenId;
                        cameraList[idx].nas_path = mn ? (mn.uri || '') : '';
                        cameraList[idx]._nas_path_edited = false;
                        nasInput.value = cameraList[idx].nas_path;
                    } else {
                        cameraList[idx].nas_id = '';
                    }
                });
                nasInput.addEventListener('input', function() {
                    markEdited();
                    camerasDirty = true;
                    cameraList[idx].nas_id = '';
                    cameraList[idx].nas_path = nasInput.value.trim();
                    cameraList[idx]._nas_path_edited = (cameraList[idx].nas_path !== (cameraList[idx]._orig_nas_path || '').trim());
                    syncNasSelectOptions();
                });
                nasSelectRefs.push({
                    sel: nasQuickSel,
                    getNasId: function() { return (cameraList[idx] && cameraList[idx].nas_id) || ''; },
                    getUri: function() { return (cameraList[idx] && cameraList[idx].nas_path) || ''; },
                    syncBoundUri: function(u) {
                        if (cameraList[idx] && cameraList[idx].nas_id) {
                            cameraList[idx].nas_path = u;
                            nasInput.value = u;
                        }
                    }
                });

                var delBtn = E('button', {
                    class: 'btn cbi-button',
                    style: 'font-size: 12px; font-weight: 750; padding: 6px 12px; border-radius: 6px; background: #fee2e2; color: #b91c1c; border: 1px solid #fca5a5; cursor: pointer;',
                    click: function() {
                        markEdited();
                        camerasDirty = true;
                        cameraList.splice(idx, 1);
                        renderCameraList();
                    }
                }, '🗑️ Xóa');

                var metaTag = '';
                if (cam.rtsp_url && cam.rtsp_url.indexOf('channel=2') !== -1) metaTag = ' • Mắt 2 (ch2)';
                else if (cam.mac) metaTag = ' • ' + cam.mac;

                var card = E('div', { style: 'display: flex; flex-direction: column; gap: 8px; background: #ffffff; padding: 10px 12px; border-radius: 8px; border: 1px solid #cbd5e1;' }, [
                    E('div', { style: 'display: flex; align-items: center; gap: 8px; flex-wrap: wrap;' }, [
                        E('label', { style: 'display: inline-flex; align-items: center; gap: 6px; font-weight: 750; font-size: 13px; color: #1e293b; min-width: 125px; cursor: pointer;' }, [
                            enChk,
                            '📹 Cam #' + (idx + 1),
                            metaTag ? E('span', { style: 'font-size:11px;color:#64748b;font-weight:600;' }, [metaTag]) : '',
                            macNoteSpan
                        ]),
                        nameInput,
                        targetInput,
                        authInput,
                        authVisBtn,
                        delBtn
                    ]),
                    E('div', { style: 'display: flex; align-items: center; gap: 8px; flex-wrap: wrap; background: #f8fafc; padding: 8px 10px; border-radius: 6px; border: 1px dashed #cbd5e1;' }, [
                        E('span', { style: 'font-size: 12px; font-weight: 750; color: #0369a1; white-space: nowrap;' }, '🤖 Bot Token Telegram (Quay ≤45MB xóa ngay):'),
                        tokInput,
                        tokVisBtn,
                        E('span', { style: 'font-size: 12px; font-weight: 750; color: #15803d; white-space: nowrap; margin-left: 4px;' }, '💾 Lưu NAS:'),
                        nasQuickSel,
                        nasInput
                    ])
                ]);
                cameraListContainer.appendChild(card);
            });
            syncNasSelectOptions();
        }
        renderCameraList();

        var scanCameraBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 12.5px; font-weight: 750; padding: 7px 14px; border-radius: 6px; background: #eff6ff; color: #1d4ed8; border: 1.5px solid #93c5fd; cursor: pointer; display: inline-flex; align-items: center; gap: 6px;',
            click: function() {
                scanCameraBtn.disabled = true;
                scanCameraBtn.textContent = '⏳ Đang quét Camera LAN...';
                scanResultBox.style.display = 'block';
                scanResultBox.innerHTML = '<span style="font-weight:700;color:#1e40af;">🔍 Đang dò cổng Camera (554, 8554, 8000, 8899, 55443) trên mạng LAN & Mesh...</span>';
                callScanCameras().then(function(res) {
                    scanCameraBtn.disabled = false;
                    scanCameraBtn.textContent = '🔍 Tự Nhận Biết Camera';
                    var found = (res && Array.isArray(res.cameras)) ? res.cameras : [];
                    scanResultBox.innerHTML = '';
                    if (found.length === 0) {
                        scanResultBox.appendChild(E('div', { style: 'font-size: 12.5px; font-weight: 700; color: #92400e;' }, '⚠️ Không phát hiện camera mới mở cổng RTSP/ONVIF trong bảng LAN hiện tại. Hãy nhập IP thủ công rồi lưu.'));
                        return;
                    }
                    scanResultBox.appendChild(E('div', { style: 'font-weight: 800; font-size: 13px; color: #1e3a8a; margin-bottom: 8px;' }, '✅ Phát hiện ' + found.length + ' thiết bị Camera IP trên mạng LAN/Mesh:'));
                    var listEl = E('div', { style: 'display: flex; flex-direction: column; gap: 6px;' });
                    found.forEach(function(fc) {
                        var existsCount = cameraList.filter(function(c) { return (c.ip || '').trim() === fc.ip; }).length;
                        var exists = existsCount > 0;
                        var labelTxt = '🎥 ' + fc.ip + '  (Port: ' + (fc.ports || []).join(', ') + ')' + (fc.hostname ? (' • ' + fc.hostname) : '') + (fc.mac ? (' • MAC ' + fc.mac) : '');
                        var labelSpan = E('span', { style: 'font-size: 12.5px; font-weight: 700; color: #0f172a; font-family: monospace;' });
                        labelSpan.textContent = labelTxt;
                        var btn = E('button', {
                            class: 'btn cbi-button',
                            style: 'font-size: 11.5px; font-weight: 750; padding: 4px 10px; border-radius: 6px; cursor: pointer; background: ' + (exists ? '#f1f5f9' : '#dcfce7') + '; color: ' + (exists ? '#334155' : '#166534') + '; border: 1px solid ' + (exists ? '#cbd5e1' : '#86efac') + ';',
                            click: function() {
                                markEdited();
                                var discPort = String(fc.rtsp_port || 554);
                                var chSug = exists ? ('rtsp://admin:admin@' + fc.ip + ':' + discPort + '/cam/realmonitor?channel=' + (existsCount + 1) + '&subtype=0') : '';
                                var newEntry = normalizeCamObj({
                                    name: fc.hostname ? (exists ? (fc.hostname + ' (Mắt ' + (existsCount + 1) + ')') : fc.hostname) : ('Camera ' + fc.ip + (exists ? (' (Mắt ' + (existsCount + 1) + ')') : '')),
                                    ip: fc.ip,
                                    rtsp_url: chSug,
                                    mac: fc.mac || '',
                                    port: discPort,
                                    enabled: true
                                }, cameraList.length);
                                if (cameraList.length === 1 && !(cameraList[0].ip || '').trim() && !(cameraList[0].rtsp_url || '').trim()) {
                                    cameraList[0] = newEntry;
                                } else {
                                    cameraList.push(newEntry);
                                }
                                camerasDirty = true;
                                renderCameraList();
                                ui.addNotification(null, E('p', ['✅ Đã thêm Camera ' + fc.ip + (discPort !== '554' ? (':' + discPort) : '') + ' vào danh sách (nhớ bấm Lưu để kích hoạt)!']), 'info');
                            }
                        }, exists ? '✅ Đã có (+ Thêm mắt #' + (existsCount + 1) + ')' : '➕ Thêm Camera Này');
                        listEl.appendChild(E('div', { style: 'display:flex;align-items:center;justify-content:space-between;gap:8px;background:#ffffff;padding:6px 10px;border-radius:6px;border:1px solid #dbeafe;flex-wrap:wrap;' }, [
                            labelSpan,
                            btn
                        ]));
                    });
                    scanResultBox.appendChild(listEl);
                }).catch(function(err) {
                    scanCameraBtn.disabled = false;
                    scanCameraBtn.textContent = '🔍 Tự Nhận Biết Camera';
                    scanResultBox.innerHTML = '';
                    scanResultBox.appendChild(E('span', { style: 'color:#b91c1c;font-weight:700;' }, ['❌ Lỗi quét Camera: ' + err]));
                });
            }
        }, '🔍 Tự Nhận Biết Camera');

        var addCameraBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 12.5px; font-weight: 750; padding: 7px 16px; border-radius: 6px; background: #f0fdf4; color: #166534; border: 1.5px solid #86efac; cursor: pointer; display: inline-flex; align-items: center; gap: 6px;',
            click: function() {
                markEdited();
                camerasDirty = true;
                cameraList.push(normalizeCamObj('', cameraList.length));
                renderCameraList();
            }
        }, '➕ Thêm Camera IP Mới');

        // Quản Lý Telegram Bot Không Giới Hạn (Đa Kênh / Đa Tài Khoản)
        function normBotObj(b, i) {
            return {
                id: (b && b.id) ? String(b.id) : '',
                name: (b && b.name) || ('Bot #' + (i + 1)),
                token: (b && b.token) || '',
                has_token: !!(b && (b.has_token || (b.token && String(b.token).trim() !== ''))),
                token_hint: (b && b.token_hint) || '',
                chat_id: (b && b.chat_id) || '',
                saved_idx: (b && typeof b.saved_idx === 'number') ? b.saved_idx : i
            };
        }
        var telegramBotsList = [];
        if (sentinelConfig.telegram_bots && Array.isArray(sentinelConfig.telegram_bots) && sentinelConfig.telegram_bots.length > 0) {
            telegramBotsList = sentinelConfig.telegram_bots.map(normBotObj);
        } else {
            telegramBotsList = [
                {
                    name: 'Bot Chính (Master)',
                    token: sentinelConfig.tg_bot_token || '',
                    has_token: !!(sentinelConfig.has_tg_bot_token || sentinelConfig.tg_bot_token),
                    token_hint: sentinelConfig.tg_bot_token_hint || '',
                    chat_id: sentinelConfig.tg_admin_id || '',
                    saved_idx: (sentinelConfig.has_tg_bot_token || sentinelConfig.tg_bot_token) ? 0 : -1
                }
            ];
        }

        var telegramBotsContainer = E('div', { style: 'display: flex; flex-direction: column; gap: 10px; margin-bottom: 12px;' });

        function renderTelegramBotsList() {
            telegramBotsContainer.innerHTML = '';
            telegramBotsList.forEach(function(bot, idx) {
                var botNameInput = E('input', {
                    type: 'text',
                    class: 'cbi-input-text',
                    value: bot.name || ('Bot #' + (idx + 1)),
                    placeholder: 'Tên Bot / Mục Đích (vd: Bot Chính, Bot Báo Cháy)',
                    style: 'width: 210px; height: 38px; font-weight: 750; border-radius: 6px; font-size: 13px;'
                });
                botNameInput.addEventListener('input', function() {
                    markEdited();
                    telegramBotsList[idx].name = botNameInput.value.trim();
                });

                var botTokenInput = E('input', {
                    type: 'password',
                    class: 'cbi-input-text',
                    value: bot.token || '',
                    placeholder: (bot.has_token && !bot.token) ? ('🔒 Đã lưu (' + (bot.token_hint || '****') + ') — để trống để giữ nguyên') : 'Telegram Bot Token (vd: 7123456789:AAH...)',
                    style: 'flex: 2; min-width: 200px; height: 38px; font-weight: 700; font-family: monospace; border-radius: 6px; font-size: 12.5px;'
                });
                botTokenInput.addEventListener('input', function() {
                    markEdited();
                    telegramBotsList[idx].token = botTokenInput.value.trim();
                });

                var botChatIdInput = E('input', {
                    type: 'text',
                    class: 'cbi-input-text',
                    value: bot.chat_id || '',
                    placeholder: 'Chat ID / Group ID (vd: 123456789 hoặc -100...)',
                    style: 'flex: 1; min-width: 140px; height: 38px; font-weight: 700; font-family: monospace; border-radius: 6px; font-size: 12.5px;'
                });
                botChatIdInput.addEventListener('input', function() {
                    markEdited();
                    telegramBotsList[idx].chat_id = botChatIdInput.value.trim();
                });

                var visBtn = E('button', {
                    class: 'btn cbi-button',
                    style: 'font-size: 12px; font-weight: 700; padding: 6px 10px; border-radius: 6px; background: #f8fafc; border: 1px solid #cbd5e1; cursor: pointer;',
                    click: function() { botTokenInput.type = (botTokenInput.type === 'password') ? 'text' : 'password'; }
                }, '👁️');

                var testBtn = E('button', {
                    class: 'btn cbi-button',
                    style: 'font-size: 11.5px; font-weight: 700; padding: 6px 12px; border-radius: 6px; background: #eff6ff; color: #1d4ed8; border: 1px solid #bfdbfe; cursor: pointer; white-space: nowrap;',
                    click: function(ev) {
                        var curT = botTokenInput.value.trim();
                        var curC = botChatIdInput.value.trim();
                        var curN = botNameInput.value.trim() || ('Bot #' + (idx + 1));
                        if ((!curT && !bot.has_token) || !curC) {
                            alert('Vui lòng nhập Token và Chat ID trước khi test!');
                            return;
                        }
                        ev.target.textContent = '⏳ Đang gửi...';
                        ev.target.disabled = true;
                        callTestTelegram(curT, curC, curN, bot.id || '').then(function(res) {
                            ev.target.textContent = '⚡ Test Bot';
                            ev.target.disabled = false;
                            if (res && res.success) {
                                ui.addNotification(null, E('p', ['✅ ' + (res.message || 'Gửi tin test Telegram thành công!')]), 'info');
                            } else {
                                ui.addNotification(null, E('p', ['❌ ' + ((res && res.message) || 'Gửi Telegram thất bại!')]), 'error');
                            }
                        }).catch(function(err) {
                            ev.target.textContent = '⚡ Test Bot';
                            ev.target.disabled = false;
                            ui.addNotification(null, E('p', ['❌ Lỗi test Telegram: ' + err]), 'error');
                        });
                    }
                }, '⚡ Test Bot');

                var delBtn = E('button', {
                    class: 'btn cbi-button',
                    style: 'font-size: 12px; font-weight: 750; padding: 6px 12px; border-radius: 6px; background: #fee2e2; color: #b91c1c; border: 1px solid #fca5a5; cursor: pointer;',
                    click: function() {
                        markEdited();
                        if (telegramBotsList.length <= 1) {
                            telegramBotsList[0] = { id: '', name: 'Bot Chính (Master)', token: '', has_token: false, token_hint: '', chat_id: '', saved_idx: -1 };
                            renderTelegramBotsList();
                            return;
                        }
                        telegramBotsList.splice(idx, 1);
                        renderTelegramBotsList();
                    }
                }, '🗑️ Xóa');

                telegramBotsContainer.appendChild(E('div', { style: 'display: flex; align-items: center; gap: 8px; background: #ffffff; padding: 10px 12px; border-radius: 8px; border: 1px solid #e2e8f0; flex-wrap: wrap;' }, [
                    E('span', { style: 'font-weight: 750; font-size: 13px; color: #1e293b; min-width: 85px;' }, '🤖 Bot #' + (idx + 1) + ':'),
                    botNameInput,
                    botTokenInput,
                    botChatIdInput,
                    visBtn,
                    testBtn,
                    delBtn
                ]));
            });
        }
        renderTelegramBotsList();

        var addTelegramBotBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 12.5px; font-weight: 750; padding: 7px 16px; border-radius: 6px; background: #eff6ff; color: #1d4ed8; border: 1.5px solid #93c5fd; cursor: pointer; display: inline-flex; align-items: center; gap: 6px;',
            click: function() {
                markEdited();
                telegramBotsList.push({
                    id: '',
                    name: 'Bot #' + (telegramBotsList.length + 1),
                    token: '',
                    has_token: false,
                    token_hint: '',
                    chat_id: '',
                    saved_idx: -1
                });
                renderTelegramBotsList();
            }
        }, '➕ Thêm Telegram Bot Mới');

        var remoteAlertBox = E('div', {});
        var accessGuideBox = E('div', {});
        var tsCtrlBox = E('div', {});
        var wanPortBox = E('div', {});
        var tunnelBox = E('div', {});

        var geminiMgr = createMultiKeyManager({
            title: '🧠 Danh Sách Google Gemini AI API Key (Nhiều Tài Khoản / Không Giới Hạn)',
            hint: '💡 Thêm nhiều API Key từ các tài khoản Google khác nhau để dự phòng hạn mức khi chạy AI Sentinel.',
            defaultPrefix: 'Gemini Key',
            icon: '🧠',
            labelPlaceholder: 'Tên tài khoản / Ghi chú',
            keyPlaceholder: 'Google Gemini API Key (vd: AIza...)',
            addLabel: '➕ Thêm Gemini Key Mới',
            initial: sentinelConfig.gemini_keys,
            fallbackKey: sentinelConfig.gemini_api_key,
            fallbackHasKey: !!sentinelConfig.has_gemini_api_key,
            fallbackHint: sentinelConfig.gemini_api_key_hint || ''
        });
        var tailscaleMgr = createMultiKeyManager({
            title: '🔑 Kho Tailscale Auth Key (Nhiều Tài Khoản / Tự Kết Nối Khi Lưu)',
            hint: '💡 Dán Key tskey-auth-... vào đây rồi bấm Lưu; hệ thống tự nạp Key #1 để kết nối ngay.',
            defaultPrefix: 'Tailscale Account',
            icon: '🛡️',
            labelPlaceholder: 'Tên tailnet / Tài khoản',
            keyPlaceholder: 'Tailscale Auth Key (vd: tskey-auth-...)',
            addLabel: '➕ Thêm Key Mới',
            initial: sentinelConfig.tailscale_keys,
            fallbackKey: sentinelConfig.tailscale_auth_key,
            fallbackHasKey: !!sentinelConfig.has_tailscale_auth_key,
            fallbackHint: sentinelConfig.tailscale_auth_key_hint || '',
            legacyId: 'ts_legacy',
            onChange: function() { if (typeof syncTsSelectOptions === 'function') syncTsSelectOptions(); }
        });

        // ---------------- KẾT NỐI TỪ XA, ĐỊA CHỈ TRUY CẬP & MỞ PORT HỢP NHẤT ----------------
        var tsSelect = E('select', { class: 'cbi-input-select', style: 'width: 100%; height: 36px; font-weight: 700; border-radius: 6px;' });

        function syncTsSelectOptions() {
            var prev = tsSelect.value;
            tsSelect.innerHTML = '';
            var keys = tailscaleMgr.getItems().filter(function(x) { return (x.key || '').trim() !== '' || x.has_key; });
            var validVals = [];
            if (keys.length === 0) {
                tsSelect.appendChild(E('option', { value: '' }, '-- Chưa có Key (nhập vào Kho Key ngay bên dưới) --'));
            } else {
                keys.forEach(function(x, i) {
                    var rawK = (x.key || '').trim();
                    var hint = rawK ? ('***' + rawK.slice(-4)) : (x.key_hint || 'Đã lưu');
                    var refId = (x.id && String(x.id).trim() !== '') ? String(x.id).trim() : String((typeof x.saved_idx === 'number' && x.saved_idx >= 0) ? x.saved_idx : i);
                    var optVal = rawK || ('saved:' + refId);
                    var lbl = (x.label || ('Tailscale #' + (i + 1))) + ' (' + hint + ')';
                    tsSelect.appendChild(E('option', { value: optVal }, [lbl]));
                    validVals.push(optVal);
                });
            }
            if (prev && validVals.indexOf(prev) !== -1) {
                tsSelect.value = prev;
            } else if (validVals.length > 0) {
                tsSelect.value = validVals[0];
            } else {
                tsSelect.value = '';
            }
        }
        syncTsSelectOptions();

        function notifyRemote(r) {
            ui.addNotification(null, E('p', [(r && (r.message || r.msg)) ? (r.message || r.msg) : 'Hoàn tất!']), (r && r.success) ? 'info' : 'error');
        }

        function isSafeHostStr(s) {
            return typeof s === 'string' && /^[A-Za-z0-9.\-:[\]]+$/.test(s.trim());
        }

        function copyTextFeedback(btn, text) {
            var done = function() {
                var old = btn.textContent;
                btn.textContent = '✓ Đã chép';
                setTimeout(function() { btn.textContent = old; }, 1400);
            };
            if (navigator.clipboard && navigator.clipboard.writeText) {
                navigator.clipboard.writeText(text).then(done).catch(done);
            } else {
                var ta = document.createElement('textarea');
                ta.value = text;
                ta.style.position = 'fixed';
                ta.style.opacity = '0';
                document.body.appendChild(ta);
                ta.select();
                try { document.execCommand('copy'); } catch (e) {}
                document.body.removeChild(ta);
                done();
            }
        }

        function buildAddrRow(badge, title, value, openUrl, hintText, highlightBg) {
            var actionBtns = [];
            if (openUrl && /^https?:\/\//i.test(openUrl)) {
                actionBtns.push(E('a', {
                    class: 'btn cbi-button cbi-button-apply',
                    href: openUrl,
                    target: '_blank',
                    rel: 'noopener noreferrer',
                    style: 'font-size: 11.5px; padding: 4px 10px; text-decoration: none; white-space: nowrap;'
                }, '🌐 Mở'));
            }
            if (value) {
                actionBtns.push(E('button', {
                    type: 'button',
                    class: 'btn cbi-button',
                    style: 'font-size: 11.5px; padding: 4px 10px; cursor: pointer; white-space: nowrap;',
                    click: function(ev) { copyTextFeedback(ev.target, value); }
                }, '📋 Copy'));
            }
            return E('div', {
                style: 'display: flex; justify-content: space-between; align-items: center; gap: 10px; padding: 8px 10px; border-radius: 7px; border: 1px solid #e2e8f0; background: ' + (highlightBg || '#ffffff') + '; flex-wrap: wrap;'
            }, [
                E('div', { style: 'min-width: 0; flex: 1;' }, [
                    E('div', { style: 'font-size: 12px; font-weight: 750; color: #1e293b;' }, [badge + ' ' + title]),
                    value
                        ? E('code', { style: 'font-size: 12.5px; font-weight: 700; color: #0f172a; word-break: break-all; display: inline-block; margin-top: 2px;' }, [value])
                        : null,
                    hintText
                        ? E('div', { style: 'font-size: 11.5px; color: #475569; margin-top: 2px;' }, [hintText])
                        : null
                ]),
                actionBtns.length ? E('div', { style: 'display: flex; gap: 6px; align-items: center;' }, actionBtns) : null
            ]);
        }

        var tsPollTimer = null;
        var statusReqGen = 0;
        var remoteRefreshErrBox = E('div', { style: 'display: none; background: #fffbeb; border: 1px solid #f59e0b; color: #92400e; padding: 8px 12px; border-radius: 8px; font-size: 12.5px; font-weight: 700; margin-bottom: 10px;' });
        var lastGoodRemoteState = (remoteState && remoteState.success === true && !remoteState._load_incomplete) ? remoteState : null;

        function invalidateStatusReq() {
            statusReqGen++;
            if (tsPollTimer) { clearTimeout(tsPollTimer); tsPollTimer = null; }
            return statusReqGen;
        }

        function showRemoteRefreshError(msg) {
            remoteRefreshErrBox.innerHTML = '';
            remoteRefreshErrBox.style.display = 'flex';
            remoteRefreshErrBox.style.justifyContent = 'space-between';
            remoteRefreshErrBox.style.alignItems = 'center';
            remoteRefreshErrBox.style.gap = '8px';
            remoteRefreshErrBox.appendChild(E('span', {}, [msg || '⚠️ Chưa làm mới được trạng thái kết nối từ xa — đang hiển thị trạng thái gần nhất.']));
            remoteRefreshErrBox.appendChild(E('button', {
                type: 'button',
                class: 'btn cbi-button',
                style: 'font-size: 11.5px; padding: 4px 10px; font-weight: 750; cursor: pointer;',
                click: function() { refreshRemotePanel(); }
            }, '🔄 Thử lại'));
        }

        function scheduleTsPoll(st) {
            if (tsPollTimer) { clearTimeout(tsPollTimer); tsPollTimer = null; }
            if (!st) return;
            var scheduledGen = statusReqGen;
            var rotPending = !!(st.tailscale_rotation_pending || st.tailscale_rotation_status === 'pending' || st.tailscale_rotation_status === 'accepted');
            var fastEnroll = !!(st.tailscale_installing || rotPending || (st.tailscale_auth_url && !st.tailscale_up) || (st.tailscale_up && st.tailscale_funnel_pending));
            var expiringTunnel = (st.tunnel_status === 'EXPIRING');
            var activeTunnel = !!(st.tunnel_status === 'RUNNING' || expiringTunnel || (st.tunnel_url && String(st.tunnel_url).trim() !== ''));
            if (fastEnroll || activeTunnel) {
                var intervalMs = (fastEnroll || expiringTunnel) ? 4000 : 15000;
                tsPollTimer = setTimeout(function() {
                    if (scheduledGen !== statusReqGen) return;
                    if (typeof sentinelTabContent !== 'undefined') {
                        if (document.body && !document.body.contains(sentinelTabContent)) return;
                        if (document.hidden || (sentinelTabContent.style && sentinelTabContent.style.display === 'none')) {
                            scheduleTsPoll(st);
                            return;
                        }
                    }
                    refreshRemotePanel();
                }, intervalMs);
            }
        }

        function refreshRemotePanel() {
            var reqGen = ++statusReqGen;
            if (tsPollTimer) { clearTimeout(tsPollTimer); tsPollTimer = null; }
            return callRemoteStatus().then(function(st) {
                if (reqGen !== statusReqGen) return;
                if (st && st.success !== false && !st._load_incomplete) {
                    remoteRefreshErrBox.style.display = 'none';
                    lastGoodRemoteState = st;
                    remoteState = st;
                    renderRemotePanel(remoteState);
                    scheduleTsPoll(remoteState);
                } else {
                    showRemoteRefreshError('⚠️ Phản hồi trạng thái kết nối từ xa chưa đầy đủ — giữ nguyên trạng thái gần nhất.');
                    if (lastGoodRemoteState) scheduleTsPoll(lastGoodRemoteState);
                }
            }).catch(function(err) {
                if (reqGen !== statusReqGen) return;
                showRemoteRefreshError('⚠️ Không thể làm mới trạng thái từ xa (' + err + ') — đang giữ trạng thái gần nhất.');
                if (lastGoodRemoteState) scheduleTsPoll(lastGoodRemoteState);
            });
        }

        function handleRemoteMutationError(err) {
            ui.addNotification(null, E('p', ['❌ Lỗi: ' + err]), 'error');
            var fallbackSt = lastGoodRemoteState || remoteState;
            if (fallbackSt) scheduleTsPoll(fallbackSt);
            refreshRemotePanel();
        }

        function renderRemotePanel(st) {
            st = st || {};
            syncTsSelectOptions();

            var adminPwUrl = (typeof L !== 'undefined' && typeof L.url === 'function')
                ? L.url('admin/system/admin')
                : '/cgi-bin/luci/admin/system/admin';

            // 0. Root password alert
            remoteAlertBox.innerHTML = '';
            if (st.has_root_password === false) {
                remoteAlertBox.appendChild(E('div', {
                    style: 'display: flex; justify-content: space-between; align-items: center; gap: 10px; flex-wrap: wrap; background: #fef3c7; border: 1px solid #f59e0b; color: #92400e; padding: 10px 14px; border-radius: 8px; font-weight: 700; font-size: 12.5px; margin-bottom: 12px;'
                }, [
                    E('span', {}, '⚠️ Router chưa đặt mật khẩu root — bắt buộc đặt mật khẩu trước khi mở cổng WAN, Funnel HTTPS hoặc Tunnel.'),
                    E('a', {
                        href: adminPwUrl,
                        style: 'background: #b45309; color: #ffffff; padding: 5px 12px; border-radius: 6px; text-decoration: none; font-size: 12px; font-weight: 750; white-space: nowrap;'
                    }, '🔑 Đặt Mật Khẩu Ngay →')
                ]));
            }

            // 1. Live Access Address & Guide Box
            accessGuideBox.innerHTML = '';
            var addrRows = [];
            var lanIp = isSafeHostStr(st.lan_ip) ? st.lan_ip.trim() : '';
            var wanIp = isSafeHostStr(st.wan_ip) ? st.wan_ip.trim() : '';
            var tsIp = isSafeHostStr(st.tailscale_ip) ? st.tailscale_ip.trim() : '';
            var tsDns = isSafeHostStr(st.tailscale_dns) ? st.tailscale_dns.trim() : '';
            var luciPort = parseInt(st.wan_luci_port, 10) || 80;
            var sshPort = parseInt(st.wan_ssh_port, 10) || 22;

            if (tsIp || tsDns) {
                var tsWebUrl = 'http://' + (tsIp || tsDns);
                addrRows.push(buildAddrRow(
                    '🛡️',
                    'Tailscale Web LuCI (Xuyên CG-NAT / 4G / 5G — Khuyên Dùng)',
                    tsWebUrl + (tsDns && tsIp ? ('  |  http://' + tsDns) : ''),
                    tsWebUrl,
                    'Cài app Tailscale trên điện thoại/máy tính cùng tài khoản rồi bấm thẳng link trên để vào Router từ bất kỳ đâu.',
                    '#f0fdf4'
                ));
                addrRows.push(buildAddrRow(
                    '💻',
                    'Tailscale SSH Terminal',
                    'ssh root@' + (tsIp || tsDns),
                    null,
                    'Dán lệnh vào Terminal/PowerShell trên máy có Tailscale để SSH vào router an toàn.',
                    '#f8fafc'
                ));
                if (st.tailscale_funnel && tsDns) {
                    var funnelUrl = 'https://' + tsDns;
                    addrRows.push(buildAddrRow(
                        '🌍',
                        'Tailscale Funnel HTTPS Công Khai (Không cần cài Tailscale trên máy khách)',
                        funnelUrl,
                        funnelUrl,
                        'Mở được trực tiếp từ mọi trình duyệt bên ngoài bằng HTTPS.',
                        '#eff6ff'
                    ));
                }
            } else {
                addrRows.push(buildAddrRow(
                    '🛡️',
                    'Tailscale VPN (Chưa bật — Nên dùng nhất)',
                    '',
                    null,
                    st.tailscale_installing
                        ? '⏳ Đang tải & cài Tailscale tự động... URL truy cập (http://100.x.y.z) sẽ tự hiện ở đây sau khi hoàn tất.'
                        : 'Dán Auth Key (tskey-auth-...) vào ô bên dưới rồi bấm Lưu hoặc Tự Cài & Kết Nối Tailscale — địa chỉ truy cập sẽ hiện ngay tại đây.',
                    '#f8fafc'
                ));
            }

            var luciUciOpen = (typeof st.wan_luci_uci_open === 'boolean') ? st.wan_luci_uci_open : !!st.wan_luci_open;
            var luciLiveState = (st.wan_luci_live_state === 'open' || st.wan_luci_live_state === 'closed' || st.wan_luci_live_state === 'unknown')
                ? st.wan_luci_live_state
                : (st.wan_luci_live_open === true ? 'open' : (st.wan_luci_live_open === false ? 'closed' : (st.wan_luci_open ? 'open' : 'closed')));
            var luciNeedClose = (luciLiveState === 'open' || luciLiveState === 'unknown' || luciUciOpen);
            var sshUciOpen = (typeof st.wan_ssh_uci_open === 'boolean') ? st.wan_ssh_uci_open : !!st.wan_ssh_open;
            var sshLiveState = (st.wan_ssh_live_state === 'open' || st.wan_ssh_live_state === 'closed' || st.wan_ssh_live_state === 'unknown')
                ? st.wan_ssh_live_state
                : (st.wan_ssh_live_open === true ? 'open' : (st.wan_ssh_live_open === false ? 'closed' : (st.wan_ssh_open ? 'open' : 'closed')));
            var sshNeedClose = (sshLiveState === 'open' || sshLiveState === 'unknown' || sshUciOpen);

            if (wanIp) {
                var wanWebUrl = 'http://' + wanIp + (luciPort === 80 ? '' : (':' + luciPort));
                var wanSshCmd = 'ssh ' + (sshPort === 22 ? '' : ('-p ' + sshPort + ' ')) + 'root@' + wanIp;
                if (luciLiveState === 'open' || luciUciOpen) {
                    addrRows.push(buildAddrRow(
                        '🔓',
                        'Web LuCI qua Port WAN (' + (st.wan_dev || 'WAN') + ')' + (luciLiveState === 'open' && !luciUciOpen ? ' — ⚠️ ĐANG MỞ TRONG NFTABLES' : ''),
                        wanWebUrl,
                        wanWebUrl,
                        (luciLiveState === 'open' && !luciUciOpen)
                            ? '⚠️ Quy tắc UCI đã xóa nhưng nftables vẫn đang mở cổng WAN — hãy bấm Đóng Web để kiểm tra và đóng hẳn!'
                            : (st.is_cgnat ? '⚠️ IP WAN này là CG-NAT / IP riêng — chỉ truy cập được trong mạng upstream, không ra Internet trực tiếp được.' : 'Cổng Web WAN đang MỞ trực tiếp từ Internet.'),
                        (luciLiveState === 'open' && !luciUciOpen) ? '#fef2f2' : (st.is_cgnat ? '#fffbeb' : '#f0fdf4')
                    ));
                }
                if (sshLiveState === 'open' || sshUciOpen) {
                    addrRows.push(buildAddrRow(
                        '🔐',
                        'SSH Terminal qua Port WAN (' + (st.wan_dev || 'WAN') + ')' + (sshLiveState === 'open' && !sshUciOpen ? ' — ⚠️ ĐANG MỞ TRONG NFTABLES' : ''),
                        wanSshCmd,
                        null,
                        (sshLiveState === 'open' && !sshUciOpen)
                            ? '⚠️ Quy tắc UCI đã xóa nhưng nftables vẫn đang mở SSH WAN — hãy bấm Đóng SSH!'
                            : (st.is_cgnat ? '⚠️ IP WAN là CG-NAT / IP riêng — ưu tiên dùng Tailscale SSH.' : 'Cổng SSH WAN đang MỞ.'),
                        (sshLiveState === 'open' && !sshUciOpen) ? '#fef2f2' : (st.is_cgnat ? '#fffbeb' : '#f8fafc')
                    ));
                }
                if (!luciNeedClose && !sshNeedClose) {
                    addrRows.push(buildAddrRow(
                        '🌐',
                        'IP WAN hiện tại' + (st.wan_dev ? (' (' + st.wan_dev + ')') : '') + ' — Port WAN đang ĐÓNG',
                        wanIp,
                        null,
                        st.is_cgnat
                            ? '⚠️ Nhà mạng cấp IP CG-NAT / IP riêng (' + wanIp + ') — Mở port WAN sẽ không vào từ ngoài Internet được, hãy dùng Tailscale hoặc Tunnel.'
                            : 'IP WAN công cộng! Bấm Mở Port Web/SSH ở cột bên phải để truy cập thẳng qua ' + wanWebUrl,
                        st.is_cgnat ? '#fffbeb' : '#f8fafc'
                    ));
                } else if ((luciLiveState === 'unknown' || sshLiveState === 'unknown') && luciLiveState !== 'open' && sshLiveState !== 'open' && !luciUciOpen && !sshUciOpen) {
                    addrRows.push(buildAddrRow(
                        '⚠️',
                        'IP WAN hiện tại' + (st.wan_dev ? (' (' + st.wan_dev + ')') : '') + ' — Chưa xác minh trạng thái nftables trực tiếp',
                        wanIp,
                        null,
                        'Không truy vấn được nftables trực tiếp — nút Đóng vẫn được giữ sẵn bên phải để đảm bảo an toàn.',
                        '#fffbeb'
                    ));
                }
            }

            if (st.tunnel_url) {
                addrRows.push(buildAddrRow(
                    '🚇',
                    'Đường Hầm Tạm Thời (' + (st.tunnel_type || 'Tunnel') + ', còn ~' + (st.tunnel_remaining || 0) + ' phút)',
                    st.tunnel_url,
                    st.tunnel_url,
                    'Link truy cập nhanh không cần cài VPN; tự ngắt khi hết giờ.',
                    '#eff6ff'
                ));
            }

            if (lanIp) {
                var lanUrl = 'http://' + lanIp;
                addrRows.push(buildAddrRow(
                    '🏠',
                    'Mạng Nội Bộ LAN / Wi-Fi Router',
                    lanUrl,
                    lanUrl,
                    null,
                    '#f8fafc'
                ));
            }

            accessGuideBox.appendChild(E('div', {
                style: 'background: #ffffff; border: 1.5px solid #bfdbfe; border-radius: 8px; padding: 12px 14px; margin-bottom: 14px;'
            }, [
                E('div', { style: 'font-weight: 800; font-size: 13.5px; color: #1e3a8a; margin-bottom: 8px;' }, '📌 Địa Chỉ Truy Cập Router & Hướng Dẫn Nhanh'),
                E('div', { style: 'display: flex; flex-direction: column; gap: 7px;' }, addrRows),
                E('div', { style: 'margin-top: 9px; padding-top: 8px; border-top: 1px dashed #cbd5e1; font-size: 12px; color: #475569; line-height: 1.55;' }, [
                    E('div', {}, '• Cách 1 (Khuyên dùng): Dùng Tailscale VPN — xuyên mọi mạng 4G/5G CG-NAT, không cần mở port, cùng lúc giữ kết nối về Máy ảo Debian.'),
                    E('div', {}, '• Cách 2 (Mở Port Router): Dùng khi có IP WAN công cộng (không CG-NAT); nên đổi sang port khác 80/22 và đặt mật khẩu root trước.'),
                    E('div', {}, '• Cách 3 (Tunnel Tạm Thời): Dùng hỗ trợ nhanh trong vài chục phút mà không cần cài ứng dụng trên điện thoại/máy tính.')
                ])
            ]));

            // 2. Column Left dynamic Tailscale controls
            var funnelChk = E('input', { type: 'checkbox', checked: !!st.tailscale_funnel });
            tsCtrlBox.innerHTML = '';
            var tsStateText = st.tailscale_installing
                ? '⏳ Đang tải & cài đặt (~1-2 phút)...'
                : (st.tailscale_installed
                    ? (st.tailscale_up ? ('🟢 Đang kết nối (' + (tsIp || '-') + (tsDns ? (' | ' + tsDns) : '') + ')') : '🟡 Đã cài sẵn (Chưa bật)')
                    : '⚙️ Chưa có binary — tự cài khi Kết nối hoặc Lưu Key');

            var tsItems = [
                E('div', { style: 'font-weight: 750; font-size: 13px; color: #0f172a; margin-bottom: 8px;' }, ['1️⃣ Tailscale VPN & Kết Nối Máy Ảo: ' + tsStateText]),
                E('div', { style: 'margin-bottom: 8px;' }, [
                    tsSelect
                ]),
                E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap; align-items: center;' }, [
                    E('label', { style: 'display: inline-flex; align-items: center; gap: 5px; font-weight: 600; font-size: 12.5px; margin-right: 4px;' }, [ funnelChk, 'Bật Funnel HTTPS' ]),
                    E('button', {
                        class: 'btn cbi-button cbi-button-apply',
                        click: function(ev) {
                            var liveKeys = tailscaleMgr.getItems().filter(function(x) { return (x.key || '').trim() !== ''; });
                            var chosenKey = tsSelect.value.trim() || (liveKeys.length > 0 ? liveKeys[0].key.trim() : '');
                            var btn = ev.target;
                            invalidateStatusReq();
                            btn.disabled = true;
                            btn.textContent = '⏳ Đang xử lý...';
                            return callTailscaleUp(chosenKey, funnelChk.checked).then(function(r) {
                                btn.disabled = false;
                                btn.textContent = '🚀 Tự Cài & Kết Nối Tailscale';
                                notifyRemote(r);
                                refreshRemotePanel();
                            }).catch(function(err) {
                                btn.disabled = false;
                                btn.textContent = '🚀 Tự Cài & Kết Nối Tailscale';
                                handleRemoteMutationError(err);
                            });
                        }
                    }, '🚀 Tự Cài & Kết Nối Tailscale'),
                    E('button', {
                        class: 'btn cbi-button cbi-button-reset',
                        click: function() {
                            invalidateStatusReq();
                            return callTailscaleDown().then(function(r) {
                                notifyRemote(r);
                                refreshRemotePanel();
                            }).catch(handleRemoteMutationError);
                        }
                    }, '⏹️ Tắt Tailscale')
                ])
            ];
            if (st.tailscale_rotation_pending || st.tailscale_rotation_status === 'pending' || st.tailscale_rotation_status === 'accepted') {
                tsItems.push(E('div', { style: 'margin-top: 8px; padding: 7px 11px; border-radius: 6px; background: #fffbeb; border: 1px solid #f59e0b; color: #92400e; font-size: 12px; font-weight: 700;' }, [
                    '⏳ Đang xử lý đổi Tailscale Auth Key' + (st.tailscale_rotation_reason ? (' (' + st.tailscale_rotation_reason + ')') : '') + ' — giao diện đang tự theo dõi kết quả...'
                ]));
            } else if (st.tailscale_rotation_status === 'failed') {
                tsItems.push(E('div', { style: 'margin-top: 8px; padding: 7px 11px; border-radius: 6px; background: #fef2f2; border: 1px solid #fca5a5; color: #991b1b; font-size: 12px; font-weight: 700;' }, [
                    '⚠️ Lần đổi Tailscale Auth Key gần nhất thất bại' + (st.tailscale_rotation_reason ? (' (' + st.tailscale_rotation_reason + ')') : '') + ' — khóa cũ vẫn được giữ nguyên.'
                ]));
            }
            if (st.tailscale_auth_url && /^https:\/\/(login|controlplane)\.tailscale\.com\//i.test(st.tailscale_auth_url) && !st.tailscale_up) {
                tsItems.push(E('div', { style: 'margin-top: 8px; padding: 8px 12px; border-radius: 6px; background: #eff6ff; border: 1px solid #93c5fd; font-size: 12.5px; font-weight: 700;' }, [
                    '🔗 Bấm để xác thực & thêm Router vào Tailscale: ',
                    E('a', { href: st.tailscale_auth_url, target: '_blank', rel: 'noopener noreferrer', style: 'color: #1d4ed8; text-decoration: underline; word-break: break-all;' }, [st.tailscale_auth_url])
                ]));
            }
            tsCtrlBox.appendChild(E('div', { style: 'margin-bottom: 10px;' }, tsItems));

            // 3. Column Right dynamic WAN Port + Tunnel controls
            var luciPortInput = E('input', { type: 'number', class: 'cbi-input-text', value: String(luciPort), min: '1', max: '65535', style: 'width: 82px; height: 34px; text-align: center; font-weight: 700;' });
            var sshPortInput = E('input', { type: 'number', class: 'cbi-input-text', value: String(sshPort), min: '1', max: '65535', style: 'width: 82px; height: 34px; text-align: center; font-weight: 700;' });
            var tunDurInput = E('input', { type: 'number', class: 'cbi-input-text', value: '15', min: '1', max: '1440', style: 'width: 82px; height: 34px; text-align: center; font-weight: 700;' });

            function wanBadgeText(liveState, uciOpen) {
                if (liveState === 'open' && !uciOpen) return '⚠️ CÒN MỞ (nftables)';
                if (liveState === 'open') return '🟢 MỞ';
                if (liveState === 'unknown') return '⚠️ KHÔNG RÕ (nft)';
                if (uciOpen) return '🟡 UCI MỞ (chưa nạp)';
                return '⚪ ĐÓNG';
            }
            function wanBadgeColor(liveState, uciOpen) {
                if (liveState === 'open' && !uciOpen) return '#dc2626';
                if (liveState === 'open') return '#16a34a';
                if (liveState === 'unknown' || uciOpen) return '#d97706';
                return '#64748b';
            }
            var _actEl = (typeof document !== 'undefined') ? document.activeElement : null;
            if (!(_actEl && wanPortBox.contains(_actEl) && (_actEl.tagName === 'INPUT' || _actEl.tagName === 'SELECT'))) {
            wanPortBox.innerHTML = '';
            wanPortBox.appendChild(E('div', { style: 'background: #ffffff; border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px; display: flex; flex-direction: column; gap: 9px;' }, [
                E('div', { style: 'font-weight: 750; font-size: 13px; color: #0f172a;' }, '2️⃣ Tự Mở Port Từ Router (Firewall WAN):'),
                E('div', { style: 'display: flex; gap: 8px; align-items: center; flex-wrap: wrap;' }, [
                    E('span', { style: 'min-width: 118px; font-weight: 600; font-size: 12.5px;' }, 'Web LuCI WAN:'),
                    luciPortInput,
                    E('span', { style: 'font-weight: 700; font-size: 12px; color: ' + wanBadgeColor(luciLiveState, luciUciOpen) + ';' }, wanBadgeText(luciLiveState, luciUciOpen)),
                    E('button', {
                        class: 'btn cbi-button ' + (luciNeedClose ? 'cbi-button-reset' : 'cbi-button-apply'),
                        click: function() {
                            invalidateStatusReq();
                            return callToggleWanPort('luci', !luciNeedClose, parseInt(luciPortInput.value, 10) || 80).then(function(r) {
                                notifyRemote(r);
                                refreshRemotePanel();
                            }).catch(handleRemoteMutationError);
                        }
                    }, luciNeedClose ? '🔒 Đóng Web' : '🔓 Mở Port Web')
                ]),
                E('div', { style: 'display: flex; gap: 8px; align-items: center; flex-wrap: wrap;' }, [
                    E('span', { style: 'min-width: 118px; font-weight: 600; font-size: 12.5px;' }, 'SSH Terminal WAN:'),
                    sshPortInput,
                    E('span', { style: 'font-weight: 700; font-size: 12px; color: ' + wanBadgeColor(sshLiveState, sshUciOpen) + ';' }, wanBadgeText(sshLiveState, sshUciOpen)),
                    E('button', {
                        class: 'btn cbi-button ' + (sshNeedClose ? 'cbi-button-reset' : 'cbi-button-apply'),
                        click: function() {
                            invalidateStatusReq();
                            return callToggleWanPort('ssh', !sshNeedClose, parseInt(sshPortInput.value, 10) || 22).then(function(r) {
                                notifyRemote(r);
                                refreshRemotePanel();
                            }).catch(handleRemoteMutationError);
                        }
                    }, sshNeedClose ? '🔒 Đóng SSH' : '🔓 Mở Port SSH')
                ])
            ]));
            }

            var tunBadgeColor = (st.tunnel_status === 'EXPIRING') ? '#dc2626' : (st.tunnel_url ? '#16a34a' : '#64748b');
            var tunBadgeLabel = (st.tunnel_status === 'EXPIRING')
                ? ('⚠️ Hết hạn — đang đóng tiến trình (' + (st.tunnel_type || 'Tunnel') + ')')
                : (st.tunnel_url ? ('🟢 Đang MỞ (' + (st.tunnel_type || 'Tunnel') + ', ~' + (st.tunnel_remaining || 0) + ' phút)') : '⚪ Đang ĐÓNG');
            if (!(_actEl && tunnelBox.contains(_actEl) && (_actEl.tagName === 'INPUT' || _actEl.tagName === 'SELECT'))) {
            tunnelBox.innerHTML = '';
            tunnelBox.appendChild(E('div', { style: 'background: #ffffff; border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px;' }, [
                E('div', { style: 'font-weight: 750; font-size: 13px; color: #0f172a; margin-bottom: 6px;' }, [
                    '3️⃣ Đường Hầm Tạm Thời (Tunnel): ',
                    E('span', { style: 'font-weight: 700; color: ' + tunBadgeColor + ';' }, [tunBadgeLabel])
                ]),
                E('div', { style: 'display: flex; gap: 8px; align-items: center; flex-wrap: wrap;' }, [
                    E('span', { style: 'font-weight: 600; font-size: 12.5px;' }, 'Thời lượng (phút):'),
                    tunDurInput,
                    E('button', {
                        class: 'btn cbi-button cbi-button-apply',
                        click: function() {
                            invalidateStatusReq();
                            return callStartTunnel(parseInt(tunDurInput.value, 10) || 15).then(function(r) {
                                if (r && r.url) ui.addNotification(null, E('p', ['✅ Đã mở Tunnel: ' + r.url]), 'info');
                                else ui.addNotification(null, E('p', [(r && r.msg) || 'Không thể khởi tạo Tunnel!']), 'error');
                                refreshRemotePanel();
                            }).catch(handleRemoteMutationError);
                        }
                    }, '🌐 Mở Tunnel'),
                    E('button', {
                        class: 'btn cbi-button cbi-button-reset',
                        click: function() {
                            invalidateStatusReq();
                            return callStopTunnel().then(function(r) {
                                notifyRemote(r);
                                refreshRemotePanel();
                            }).catch(handleRemoteMutationError);
                        }
                    }, '⏹️ Đóng Tunnel')
                ])
            ]));
            }
        }
        renderRemotePanel(remoteState);
        if (remoteState && remoteState._load_incomplete) {
            showRemoteRefreshError('⏳ Trạng thái kết nối từ xa tải chậm — đang tự làm mới...');
            refreshRemotePanel();
        } else {
            scheduleTsPoll(remoteState);
        }

        function executeSaveAllConfig(triggerBtn, idleLabel) {
            if (vaultCorrupt || !vaultLoaded || !(typeof vaultRevision === 'number' && vaultRevision >= 1)) {
                ui.addNotification(null, E('p', [vaultCorrupt
                    ? '❌ Tệp Kho Key (Vault) đang bị lỗi định dạng — đã khóa nút Lưu để tránh ghi đè mất dữ liệu gốc!'
                    : '⚠️ Chưa nạp được bản chụp Vault đầy đủ (revision hợp lệ). Hãy bấm "⚡ Nạp Lại Toàn Bộ Key Từ Vault" trước khi lưu để tránh ghi đè mất dữ liệu cũ!']), 'error');
                return Promise.resolve();
            }
            var t_own = teleOwnerInput.value.trim() || 'Anh Duy';
            var t_emg = emgPhoneInput.value.trim();
            var t_cl = cloudRemoteInput.value.trim();

            var submitCameras = undefined;
            if (camerasDirty) {
                var cleanCameras = [];
                cameraList.forEach(function(c, idx) {
                    var obj = normalizeCamObj(c, idx);
                    var tgt = (obj.ip || obj.rtsp_url || '').trim();
                    if (tgt) {
                        var camTok = (obj.bot_token || '').trim();
                        var sameOrigDest = (
                            (obj.ip || '').trim().toLowerCase() === (obj._orig_ip || '').trim().toLowerCase() &&
                            (obj.port || '').trim() === (obj._orig_port || '').trim()
                        );
                        var keepRtspUrl = !!(
                            obj.id &&
                            obj.rtsp_url_redacted &&
                            !obj._rtsp_edited &&
                            sameOrigDest &&
                            (obj.rtsp_url || '').trim() === (obj._orig_rtsp_url || '').trim()
                        );
                        var keepNasPath = !!(
                            !(obj.nas_id || '').trim() &&
                            obj.id &&
                            obj.nas_path_redacted &&
                            !obj._nas_path_edited &&
                            (obj.nas_path || '').trim() === (obj._orig_nas_path || '').trim()
                        );
                        cleanCameras.push({
                            id: obj.id || '',
                            name: (obj.name || '').trim() || ('Camera #' + (cleanCameras.length + 1)),
                            ip: (obj.ip || '').trim(),
                            port: (obj.port || '').trim(),
                            rtsp_url: keepRtspUrl ? (obj._orig_rtsp_url || '').trim() : (obj.rtsp_url || '').trim(),
                            keep_rtsp_url: keepRtspUrl,
                            auth: (obj.auth || '').trim(),
                            mac: (obj.mac || '').trim(),
                            bot_token: camTok,
                            keep_bot_token: !!(obj.has_bot_token && !camTok),
                            chat_id: (obj.chat_id || '').trim(),
                            nas_id: (obj.nas_id || '').trim(),
                            nas_path: keepNasPath ? (obj._orig_nas_path || '').trim() : (obj.nas_path || '').trim(),
                            keep_nas_path: keepNasPath,
                            duration: obj.duration || '10',
                            enabled: obj.enabled !== false
                        });
                    }
                });
                submitCameras = cleanCameras;
            }

            var cleanBots = [];
            telegramBotsList.forEach(function(b) {
                var n = (b.name || '').trim();
                var t = (b.token || '').trim();
                var c = (b.chat_id || '').trim();
                if ((t || b.has_token) && c) {
                    cleanBots.push({
                        id: b.id || '',
                        name: n,
                        token: t,
                        keep_secret: !!(b.has_token && !t),
                        saved_idx: (typeof b.saved_idx === 'number') ? b.saved_idx : -1,
                        chat_id: c
                    });
                }
            });

            var cleanGemini = [];
            geminiMgr.getItems().forEach(function(g, i) {
                var k = (g.key || '').trim();
                var l = (g.label || '').trim() || ('Gemini #' + (i + 1));
                if (k || g.has_key) {
                    cleanGemini.push({
                        id: g.id || '',
                        label: l,
                        key: k,
                        keep_secret: !!(g.has_key && !k),
                        saved_idx: (typeof g.saved_idx === 'number') ? g.saved_idx : -1
                    });
                }
            });

            var cleanTailscale = [];
            tailscaleMgr.getItems().forEach(function(t, i) {
                var k = (t.key || '').trim();
                var l = (t.label || '').trim() || ('Tailscale #' + (i + 1));
                if (k || t.has_key) {
                    cleanTailscale.push({
                        id: t.id || '',
                        label: l,
                        key: k,
                        keep_secret: !!(t.has_key && !k),
                        saved_idx: (typeof t.saved_idx === 'number') ? t.saved_idx : -1
                    });
                }
            });

            var t_tok = cleanBots.length > 0 ? cleanBots[0].token : '';
            var t_adm = cleanBots.length > 0 ? cleanBots[0].chat_id : '';
            var t_gem = cleanGemini.length > 0 ? cleanGemini[0].key : '';
            var t_ts = cleanTailscale.length > 0 ? cleanTailscale[0].key : '';

            var submitNasTargets = undefined;
            if (nasDirty) {
                var cleanNasTargets = [];
                nasList.forEach(function(n) {
                    var u = (n.uri || '').trim();
                    if (u) {
                        var a = (n.auth || '').trim();
                        var keepUri = !!(
                            n.id &&
                            n.uri_redacted &&
                            !n._uri_edited &&
                            u === (n._orig_uri || '').trim()
                        );
                        cleanNasTargets.push({
                            id: n.id || ('nas_' + (cleanNasTargets.length + 1)),
                            name: (n.name || '').trim() || ('NAS #' + (cleanNasTargets.length + 1)),
                            mode: n.mode || 'wired',
                            uri: u,
                            keep_uri: keepUri,
                            auth: a,
                            keep_auth: !!(n.has_auth && !a)
                        });
                    }
                });
                submitNasTargets = cleanNasTargets;
            }

            var mySeq = ++saveSeq;
            var snapEditGen = editGen;
            triggerBtn.textContent = '⏳ Đang lưu...';
            triggerBtn.disabled = true;
            return callSetSentinelConfig(vaultRevision, t_tok, t_adm, t_own, t_emg, t_gem, t_ts, t_cl, cleanBots, cleanGemini, cleanTailscale, submitCameras, submitNasTargets).then(function(r) {
                if (!r || r.success !== true) {
                    triggerBtn.textContent = idleLabel;
                    if (r && r.vault_saved === true && typeof r.revision === 'number' && r.revision >= 1) {
                        vaultRevision = r.revision;
                    }
                    if (r && (r.vault_corrupt === true || r.code === 'vault_corrupt' || r.code === 'uci_corrupt')) {
                        vaultCorrupt = true;
                        vaultLoaded = false;
                        vaultRevision = 0;
                        vaultLoadWarn.textContent = '❌ ' + (r.message || 'Tệp Kho Key (Vault) bị lỗi định dạng — nút Lưu đã bị khóa để bảo toàn dữ liệu gốc!');
                        vaultLoadWarn.style.display = 'block';
                        saveAllSentinelBtn.disabled = true;
                    } else {
                        triggerBtn.disabled = false;
                    }
                    ui.addNotification(null, E('p', ['❌ ' + ((r && r.message) || 'Lưu cấu hình thất bại!')]), 'error');
                    return;
                }
                if (typeof r.revision === 'number' && r.revision >= 1) vaultRevision = r.revision;
                var preservedNewerEdits = false;
                return callLoadVaultKeys().then(function(vr) {
                    if (isCompleteVaultSnapshot(vr)) {
                        vaultLoaded = true;
                        // Apply refreshed snapshot AND adopt fetched revision ONLY if user made NO newer edits while save/reload was in flight!
                        if (mySeq === saveSeq && editGen === snapEditGen) {
                            vaultRevision = vr.revision;
                            camerasDirty = false;
                            nasDirty = false;
                            applyVaultData(vr);
                        } else {
                            preservedNewerEdits = true;
                        }
                    }
                }).catch(function() {}).then(function() {
                    triggerBtn.textContent = idleLabel;
                    triggerBtn.disabled = false;
                    syncTsSelectOptions();
                    if (t_ts || (r && r.tailscale_pending_auth)) {
                        refreshRemotePanel();
                        setTimeout(function() { refreshRemotePanel(); }, 2000);
                    }
                    var msg = (r && r.message) || '✅ Đã lưu toàn bộ Kho Key đa tài khoản & tự kích hoạt Tailscale!';
                    if (preservedNewerEdits) {
                        msg += ' (Đã giữ nguyên các chỉnh sửa mới bạn vừa gõ trong lúc lưu — hãy bấm Lưu lần nữa để áp dụng!)';
                    }
                    ui.addNotification(null, E('p', [msg]), 'info');
                });
            }).catch(function(err) {
                triggerBtn.textContent = idleLabel;
                triggerBtn.disabled = false;
                ui.addNotification(null, E('p', ['❌ Lỗi lưu cấu hình: ' + err]), 'error');
            });
        }

        function applyVaultData(r) {
            if (typeof r.revision === 'number') vaultRevision = r.revision;
            if (r.tg_owner_name) teleOwnerInput.value = r.tg_owner_name;
            emgPhoneInput.value = r.emergency_phone || '';
            cloudRemoteInput.value = r.cloud_remote || '';
            if (Array.isArray(r.nas_targets)) {
                nasList = r.nas_targets.map(function(n, idx) {
                    return {
                        id: n.id || ('nas_' + (idx + 1)),
                        name: n.name || ('NAS #' + (idx + 1)),
                        mode: n.mode || 'wired',
                        uri: n.uri || '',
                        _orig_uri: n.uri || '',
                        uri_redacted: !!n.uri_redacted,
                        _uri_edited: false,
                        auth: n.auth || '',
                        has_auth: !!(n.has_auth || (n.auth && String(n.auth).trim() !== '')),
                        auth_hint: n.auth_hint || ''
                    };
                });
                renderNasList();
            }
            if (Array.isArray(r.cameras)) {
                cameraList = r.cameras.map(normalizeCamObj);
                renderCameraList();
            }
            if (Array.isArray(r.telegram_bots) && r.telegram_bots.length > 0) {
                telegramBotsList = r.telegram_bots.map(normBotObj);
            } else if (r.tg_bot_token || r.has_tg_bot_token || r.tg_admin_id) {
                telegramBotsList = [{
                    name: 'Bot Chính (Master)',
                    token: r.tg_bot_token || '',
                    has_token: !!(r.has_tg_bot_token || r.tg_bot_token),
                    token_hint: r.tg_bot_token_hint || '',
                    chat_id: r.tg_admin_id || '',
                    saved_idx: (r.has_tg_bot_token || r.tg_bot_token) ? 0 : -1
                }];
            } else if (Array.isArray(r.telegram_bots)) {
                telegramBotsList = [];
            }
            renderTelegramBotsList();
            geminiMgr.setItems(r.gemini_keys, r.gemini_api_key, !!r.has_gemini_api_key, r.gemini_api_key_hint || '');
            tailscaleMgr.setItems(r.tailscale_keys, r.tailscale_auth_key, !!r.has_tailscale_auth_key, r.tailscale_auth_key_hint || '');
            syncTsSelectOptions();
        }

        var saveAllSentinelBtn = E('button', {
            class: 'btn cbi-button cbi-button-action',
            disabled: !vaultLoaded,
            style: 'font-weight: 750; font-size: 13px; padding: 9px 22px; border-radius: 6px;',
            click: function() { return executeSaveAllConfig(saveAllSentinelBtn, '💾 Lưu Toàn Bộ Cấu Hình, Kho Key & Từ Xa'); }
        }, '💾 Lưu Toàn Bộ Cấu Hình, Kho Key & Từ Xa');

        var vaultLoadWarn = E('div', {
            style: (vaultLoaded ? 'display: none;' : 'display: block;') + ' background: #fef2f2; color: #991b1b; border: 1.5px solid #fca5a5; border-radius: 8px; padding: 10px 14px; margin-bottom: 12px; font-size: 13px; font-weight: 700;'
        }, [ vaultCorrupt
            ? ('❌ ' + (sentinelConfig.message || 'Tệp Kho Key (Vault) bị lỗi định dạng — nút Lưu đã bị khóa để bảo toàn dữ liệu gốc!'))
            : '⚠️ Đang chờ nạp Vault an toàn (hoặc lần nạp đầu bị chậm). Nút Lưu tạm khóa để chống ghi đè mất dữ liệu — hãy bấm "⚡ Nạp Lại Toàn Bộ Key Từ Vault".' ]);

        function markVaultReady(r, snapGen) {
            if (!isCompleteVaultSnapshot(r)) {
                vaultCorrupt = !!(r && (r.vault_corrupt === true || r.code === 'vault_corrupt' || r.code === 'uci_corrupt'));
                vaultLoaded = false;
                vaultRevision = 0;
                if (vaultCorrupt) {
                    vaultLoadWarn.textContent = '❌ ' + ((r && r.message) || 'Tệp Kho Key (Vault) bị lỗi định dạng — nút Lưu đã bị khóa để bảo toàn dữ liệu gốc!');
                }
                vaultLoadWarn.style.display = 'block';
                saveAllSentinelBtn.disabled = true;
                return false;
            }
            vaultCorrupt = false;
            vaultLoaded = true;
            vaultLoadWarn.style.display = 'none';
            saveAllSentinelBtn.disabled = false;
            if (snapGen === undefined || editGen === snapGen) {
                vaultRevision = r.revision;
                camerasDirty = false;
                nasDirty = false;
                applyVaultData(r);
            } else {
                ui.addNotification(null, E('p', ['⚠️ Bạn đang chỉnh sửa dở trong lúc nạp Vault nền — giữ nguyên dữ liệu & revision đang sửa; hãy bấm "Nạp Lại" nếu muốn lấy bản mới nhất từ Router!']), 'warning');
            }
            return true;
        }

        if (!vaultLoaded) {
            var initEditGen = editGen;
            callLoadVaultKeys().then(function(r) {
                markVaultReady(r, initEditGen);
            }).catch(function() {});
        }

        var loadVaultBtn = E('button', {
            class: 'btn cbi-button',
            style: 'font-size: 13px; font-weight: 750; padding: 9px 18px; border-radius: 6px; background: #f0fdf4; color: #166534; border: 1.5px solid #86efac; cursor: pointer;',
            click: function() {
                var reloadEditGen = editGen;
                loadVaultBtn.textContent = '⏳ Đang nạp Vault...';
                callLoadVaultKeys().then(function(r) {
                    loadVaultBtn.textContent = '⚡ Nạp Lại Toàn Bộ Key Từ Vault';
                    if (markVaultReady(r, reloadEditGen)) {
                        refreshRemotePanel();
                        var note = (editGen === reloadEditGen)
                            ? '✅ Đã nạp đầy đủ Key đa tài khoản từ Vault an toàn!'
                            : '✅ Đã đồng bộ phiên bản Vault mới (giữ nguyên các chỉnh sửa bạn vừa gõ trong lúc nạp)!';
                        ui.addNotification(null, E('p', [note]), 'info');
                    } else {
                        ui.addNotification(null, E('p', ['⚠️ Chưa nạp được bản chụp Vault đầy đủ (thiếu ucode hoặc revision không hợp lệ). Nút Lưu vẫn khóa để bảo vệ dữ liệu!']), 'warning');
                    }
                }).catch(function(err) {
                    loadVaultBtn.textContent = '⚡ Nạp Lại Toàn Bộ Key Từ Vault';
                    ui.addNotification(null, E('p', ['❌ Lỗi nạp Vault: ' + err]), 'error');
                });
            }
        }, '⚡ Nạp Lại Toàn Bộ Key Từ Vault');

        tailscaleMgr.section.style.marginBottom = '10px';
        tailscaleMgr.section.style.padding = '10px 12px';

        var sentinelTabContent = E('div', { class: 'cbi-section', style: 'display: none; padding: 20px; background: #ffffff; border-radius: 10px; border: 1px solid #e2e8f0;' }, [
            E('h3', { style: 'margin-top: 0; font-size: 18px; font-weight: 800; color: #1e293b; border-bottom: 1px solid #f1f5f9; padding-bottom: 10px;' }, '🤖 Telegram, AI Sentinel, Kho Key Đa Tài Khoản & Kết Nối Từ Xa'),
            vaultLoadWarn,
            E('div', { style: 'border: 1px solid #f1f5f9; border-radius: 8px; padding: 16px; background: #fafafa; margin-bottom: 14px;' }, [
                E('div', { style: 'font-weight: 800; font-size: 14.5px; margin-bottom: 12px; color: #0f172a; border-bottom: 1px solid #e2e8f0; padding-bottom: 6px;' }, '🔑 Thông Tin Chủ Sở Hữu & Hệ Thống (Zero-Leak Vault):'),
                E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(260px, 1fr)); gap: 12px;' }, [
                    E('div', {}, [
                        E('div', { style: 'font-weight: 750; font-size: 13px; margin-bottom: 4px; color: #334155;' }, '👑 Tên Router / Chủ Sở Hữu:'),
                        teleOwnerInput
                    ]),
                    E('div', {}, [
                        E('div', { style: 'font-weight: 750; font-size: 13px; margin-bottom: 4px; color: #334155;' }, '📞 SĐT Khẩn Cấp Báo Động (SMS/Call):'),
                        emgPhoneInput
                    ]),
                    E('div', {}, [
                        E('div', { style: 'font-weight: 750; font-size: 13px; margin-bottom: 4px; color: #334155;' }, '☁️ Rclone Cloud Storage Remote:'),
                        cloudRemoteInput
                    ])
                ])
            ]),
            E('div', { style: 'border: 1px solid #f1f5f9; border-radius: 8px; padding: 16px; background: #fafafa; margin-bottom: 16px;' }, [
                E('div', { style: 'display: flex; justify-content: space-between; align-items: center; margin-bottom: 12px; border-bottom: 1px solid #e2e8f0; padding-bottom: 6px; flex-wrap: wrap; gap: 8px;' }, [
                    E('div', { style: 'font-weight: 800; font-size: 14.5px; color: #0f172a;' }, '🤖 Quản Lý Telegram Bot & Tài Khoản Cảnh Báo (Không Giới Hạn):'),
                    addTelegramBotBtn
                ]),
                E('div', { style: 'font-size: 12px; color: #64748b; margin-bottom: 10px;' }, '💡 Hỗ trợ thêm nhiều Bot / Chat ID độc lập cho từng mục đích hoặc từng nhóm quản trị.'),
                telegramBotsContainer
            ]),
            geminiMgr.section,
            E('div', { style: 'border: 1px solid #f1f5f9; border-radius: 8px; padding: 16px; background: #fafafa; margin-bottom: 16px;' }, [
                E('div', { style: 'display: flex; justify-content: space-between; align-items: center; margin-bottom: 10px; border-bottom: 1px solid #e2e8f0; padding-bottom: 6px; flex-wrap: wrap; gap: 8px;' }, [
                    E('div', { style: 'font-weight: 800; font-size: 14.5px; color: #0f172a;' }, '💾 Quản Lý NAS Lưu Trữ (Có Dây USB/eMMC & Điện Thoại Cũ Wi-Fi):'),
                    E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap; align-items: center;' }, [
                        scanNasBtn,
                        addWiredNasBtn,
                        addWifiPhoneNasBtn
                    ])
                ]),
                E('div', { style: 'font-size: 12px; color: #475569; background: #f8fafc; border-left: 3px solid #0ea5e9; padding: 8px 10px; border-radius: 4px; margin-bottom: 10px; line-height: 1.5;' }, '💡 Cách dùng Điện Thoại Cũ làm NAS Wi-Fi: cài app "WiFi FTP Server" / "Primitive FTPd" trên Android -> bật Serve (Port 2121), bật giữ Wi-Fi khi tắt màn hình -> bấm "Tự Quét NAS" (hoặc dùng cáp USB bật USB Debugging để dùng adb://).'),
                nasScanBox,
                nasListContainer
            ]),
            E('div', { style: 'border: 1px solid #f1f5f9; border-radius: 8px; padding: 16px; background: #fafafa; margin-bottom: 16px;' }, [
                E('div', { style: 'display: flex; justify-content: space-between; align-items: center; margin-bottom: 12px; border-bottom: 1px solid #e2e8f0; padding-bottom: 6px; flex-wrap: wrap; gap: 8px;' }, [
                    E('div', { style: 'font-weight: 800; font-size: 14.5px; color: #0f172a;' }, '📹 Quản Lý Camera IP Sentinel (Mở Rộng Không Giới Hạn):'),
                    E('div', { style: 'display: flex; gap: 8px; flex-wrap: wrap; align-items: center;' }, [
                        scanCameraBtn,
                        addCameraBtn
                    ])
                ]),
                E('div', { style: 'font-size: 12px; color: #64748b; margin-bottom: 10px;' }, '💡 Nhập IP Camera (hoặc bấm Tự Nhận Biết Camera). Clip quay giới hạn ≤45MB: đẩy Telegram thành công sẽ tự xóa ngay file tạm, đồng thời sao lưu vào NAS nếu có điền ô Lưu NAS.'),
                scanResultBox,
                cameraListContainer
            ]),
            E('div', { style: 'border: 1.5px solid #bfdbfe; border-radius: 10px; padding: 16px; background: #f8fafc; margin-bottom: 16px;' }, [
                E('div', { style: 'font-weight: 800; font-size: 15.5px; color: #0f172a; margin-bottom: 12px; border-bottom: 1px solid #dbeafe; padding-bottom: 8px;' }, '🌐 Truy Cập Từ Xa, Tailscale Key, Mở Port Router & Địa Chỉ Truy Cập'),
                remoteRefreshErrBox,
                remoteAlertBox,
                accessGuideBox,
                E('div', { style: 'display: grid; grid-template-columns: repeat(auto-fit, minmax(340px, 1fr)); gap: 14px; align-items: start;' }, [
                    E('div', { style: 'background: #ffffff; border: 1px solid #e2e8f0; border-radius: 8px; padding: 12px 14px;' }, [
                        tsCtrlBox,
                        tailscaleMgr.section
                    ]),
                    E('div', { style: 'display: flex; flex-direction: column; gap: 12px;' }, [
                        wanPortBox,
                        tunnelBox
                    ])
                ])
            ]),
            E('div', { style: 'display: flex; gap: 10px; align-items: center; flex-wrap: wrap;' }, [
                saveAllSentinelBtn,
                loadVaultBtn
            ])
        ]);
        sentinelTabContent._onShow = function() {
            refreshRemotePanel();
        };
        return sentinelTabContent;
    }
});
// [/VERIFIED-GOLDEN]
