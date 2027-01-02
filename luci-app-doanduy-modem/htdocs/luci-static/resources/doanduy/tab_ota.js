'use strict';
'require baseclass';
'require rpc';
'require ui';

var callHealth = rpc.declare({ object: 'doanduy.ota', method: 'health', expect: {} });
var callOtaStatus      = rpc.declare({ object: 'doanduy.ota', method: 'status', expect: {} });
var callOtaCheck       = rpc.declare({ object: 'doanduy.ota', method: 'check', expect: {} });
var callOtaSetConfig   = rpc.declare({ object: 'doanduy.ota', method: 'setConfig', params: ['mode', 'night_time', 'check_interval_hours', 'telegram_notify', 'auto_mesh_leaves'], expect: {} });
var callOtaUpgradeApp  = rpc.declare({ object: 'doanduy.ota', method: 'upgradeApp', params: ['force'], expect: {} });
var callOtaUpgradeRom  = rpc.declare({ object: 'doanduy.ota', method: 'upgradeRom', params: ['force'], expect: {} });
var callOtaMeshCheck     = rpc.declare({ object: 'doanduy.ota', method: 'meshCheck', expect: {} });
var callOtaMeshUpgrade   = rpc.declare({ object: 'doanduy.ota', method: 'meshUpgrade', params: ['kind'], expect: {} });
var callOtaExportProfile = rpc.declare({ object: 'doanduy.ota', method: 'exportProfile', expect: {} });
var callOtaImportProfile = rpc.declare({ object: 'doanduy.ota', method: 'importProfile', params: ['b64'], expect: {} });
var callOtaPreviewProfile = rpc.declare({ object: 'doanduy.ota', method: 'previewProfile', params: ['b64'], expect: {} });
var callOtaPreflightRom  = rpc.declare({ object: 'doanduy.ota', method: 'preflightRom', expect: {} });

function fmtMB(bytes) {
	if (!bytes || bytes <= 0) return '—';
	return (bytes / (1024 * 1024)).toFixed(2) + ' MB';
}

function fmtRomBuild(ver, sha) {
	if (!ver) return 'Chưa có';
	var m = String(ver).match(/-r(\d+)(?:-a\d+)?$/);
	var extra = [];
	if (m && m[1]) extra.push('Build #' + m[1]);
	if (sha) extra.push('Commit ' + String(sha).slice(0, 7));
	return extra.length ? (ver + ' (' + extra.join(' · ') + ')') : ver;
}

function fmtPubTime(iso) {
	if (!iso) return '';
	var d = new Date(iso);
	if (isNaN(d.getTime())) return String(iso);
	try {
		return d.toLocaleString('vi-VN', { hour12: false });
	} catch (e) {
		return String(iso);
	}
}

function renderChangelogBox(items, publishedAt, accentColor) {
	var arr = Array.isArray(items) ? items.filter(function(x) { return typeof x === 'string' && x.trim().length > 0; }).slice(0, 6) : [];
	var pubStr = fmtPubTime(publishedAt);
	if (!arr.length && !pubStr) {
		return E('div', { style: 'font-size:11.5px; color:#94a3b8; margin-bottom:10px; font-style:italic;' }, ['ℹ️ Chưa có ghi chú thay đổi từ bản cũ này (sẽ tự hiển thị từ bản build mới).']);
	}
	var headKids = [
		E('span', { style: 'font-weight:700; font-size:12px; color:' + (accentColor || '#1e40af') + ';' }, ['✨ Cải tiến ở bản này'])
	];
	if (pubStr) {
		headKids.push(E('span', { style: 'font-size:11px; color:#64748b;' }, ['🕒 ' + pubStr]));
	}
	var body = arr.length
		? E('ul', { style: 'margin:5px 0 0 16px; padding:0; font-size:12px; color:#334155; line-height:1.45;' },
			arr.map(function(line) { return E('li', { style: 'margin-bottom:2px;' }, [String(line)]); }))
		: E('div', { style: 'font-size:11.5px; color:#64748b; margin-top:4px;' }, ['Bản build mới nhất đã phát hành — chưa có tóm tắt commit riêng.']);
	return E('div', { style: 'margin-bottom:10px; padding:8px 10px; border-radius:8px; background:#ffffff; border:1px solid #e2e8f0; border-left:3px solid ' + (accentColor || '#2563eb') + ';' }, [
		E('div', { style: 'display:flex; justify-content:space-between; align-items:center; gap:8px; flex-wrap:wrap;' }, headKids),
		body
	]);
}

function shortSha(s) {
	if (!s || s.length < 16) return s || '—';
	return s.slice(0, 12) + '…' + s.slice(-6);
}

return baseclass.extend({
	renderPane: function(sharedCtx) {
		var previousCpu = null, healthPending = false;
		var healthBox = E('div', { style: 'margin-bottom:14px;line-height:1.7' });
		function loadHealth() {
			if (healthPending) return;
			healthPending = true;
			var start = Date.now();
			return callHealth().then(function(h) {
				if (!h || !h.ram_kb) throw new Error();
				var ticks = +h.ticks, idle = +h.idle, cpu = null;
				if (previousCpu && ticks > previousCpu.ticks && idle >= previousCpu.idle && idle - previousCpu.idle <= ticks - previousCpu.ticks)
					cpu = Math.round(100 * (1 - (idle - previousCpu.idle) / (ticks - previousCpu.ticks)));
				previousCpu = { ticks: ticks, idle: idle };
				var report = {
					cpu_percent: cpu, watchdog_log_bytes: +h.log_bytes,
					ram_kb: +h.ram_kb, available_kb: +h.available_kb, load1: +h.load1, cores: +h.cores,
					tmp_kb: +h.tmp_kb, overlay_kb: +h.overlay_kb, rpc_ms: Date.now() - start,
					missing: ['arping', 'bridge', 'stty'].filter(function(k) {
						return String(h.missing).split(/\s+/).indexOf(k) >= 0;
					}),
					nft_bridge: ['installed', 'loaded'].indexOf(h.nft_bridge) >= 0 ? h.nft_bridge : 'unknown',
					events: String(h.events || '').replace(/[^0-5]/g, '').slice(-8)
				};
				var labels = ['Chưa phục hồi', 'Phục hồi tầng 1', 'Phục hồi tầng 2', 'Phục hồi tầng 3', 'Phục hồi tầng 4', 'WWAN chưa nhận IP'];
				var packages = { arping: 'iputils-arping (Mesh dây cần kiểm tra IP)', bridge: 'ip-bridge', stty: 'coreutils-stty' };
				var warnings = report.missing.map(function(k) { return 'Thiếu ' + k + ' — kiểm tra ' + packages[k]; });
				if (report.nft_bridge === 'unknown') warnings.push('Chưa xác minh được kmod-nft-bridge trên firmware này.');
				if (report.available_kb >= 0 && report.available_kb < report.ram_kb / 10) warnings.push('RAM khả dụng dưới 10%.');
				if (report.tmp_kb >= 0 && report.tmp_kb < 8192) warnings.push('/tmp còn dưới 8 MiB.');
				if (report.overlay_kb >= 0 && report.overlay_kb < 4096) warnings.push('/overlay còn dưới 4 MiB.');
				function mib(k) { return k < 0 ? '—' : (k / 1024).toFixed(1) + ' MiB'; }
				healthBox.textContent = '';
				healthBox.appendChild(E('div', { class: 'cbi-section' }, [
					E('strong', {}, ['Tình trạng hệ thống • ' + new Date().toLocaleTimeString()]),
					E('div', {}, ['RAM khả dụng ' + mib(report.available_kb) + ' / ' + mib(report.ram_kb) +
						' · Tải 1 phút ' + report.load1 + ' (' + report.cores + ' lõi) · RPC ' + report.rpc_ms + ' ms']),
					E('div', {}, ['CPU ' + (cpu === null ? '· Bấm Đo lại để xem mức dùng' : cpu + '% từ lần đo trước') +
						' · Log Watchdog ' + (report.watchdog_log_bytes >= 0 ? Math.ceil(report.watchdog_log_bytes / 1024) + ' KiB' : '—')]),
					E('div', {}, ['Còn trống  /tmp ' + mib(report.tmp_kb) + ' · /overlay ' + mib(report.overlay_kb)]),
					E('div', {}, ['Watchdog gần đây · ' + (report.events.split('').map(function(n) { return labels[n]; }).join(' → ') || 'Chưa có dữ liệu')]),
					E('div', { style: 'color:#b45309' }, warnings.map(function(w) { return E('div', {}, [w]); })),
					E('button', { type: 'button', class: 'btn', click: loadHealth }, 'Đo lại'),
					E('button', { type: 'button', class: 'btn', click: function() {
						var url = URL.createObjectURL(new Blob([JSON.stringify(report, null, 2)], { type: 'application/json' }));
						var a = document.createElement('a');
						a.href = url;
						a.download = 'doanduy-health.json';
						a.click();
						setTimeout(function() { URL.revokeObjectURL(url); }, 1000);
					} }, 'Tải báo cáo ẩn danh')
				]));
			}).catch(function() { healthBox.textContent = 'Chưa đọc được thông số hệ thống. Hãy kiểm tra phiên bản RPC và quyền truy cập.'; }).then(function() { healthPending = false; });
		}

		var statusBox = E('div', { style: 'margin-bottom:14px;' }, '⏳ Đang tải trạng thái OTA...');
		var cardsRow  = E('div', { style: 'display:grid; grid-template-columns:repeat(auto-fit, minmax(300px, 1fr)); gap:14px; margin-bottom:16px;' });
		var meshBox   = E('div', { style: 'margin-bottom:16px;' });
		var logBox    = E('div', { style: 'padding:10px 14px; border-radius:8px; background:#0f172a; color:#e2e8f0; font-family:monospace; font-size:12px; margin-bottom:14px; display:none;' });

		var selMode   = E('select', { class: 'cbi-input-select', style: 'min-width:260px;', change: function() { inpTime.disabled = (selMode.value === 'manual'); } }, [
			E('option', { value: 'manual' },   '🔔 Chỉ thông báo (Chủ máy tự bấm cập nhật)'),
			E('option', { value: 'auto_app' }, '🌙 Tự cập nhật App ban đêm (Không reboot, giữ 5G/Mesh)'),
			E('option', { value: 'auto_all' }, '🚀 Tự cập nhật cả App + ROM ban đêm (Cùng nhánh)')
		]);
		var inpTime   = E('input', { type: 'text', class: 'cbi-input-text', value: '04:45', style: 'width:90px;', placeholder: '04:45' });
		var chkTg     = E('input', { type: 'checkbox', checked: true });
		var chkMesh   = E('input', { type: 'checkbox', checked: true });
		var pollTimer = null;
		var autoCheckDone = false;

		function setBannerLog(st, msg) {
			logBox.style.display = msg ? 'block' : 'none';
			var col = (st === 'error') ? '#fca5a5' : (st === 'done' || st === 'flashing' ? '#86efac' : '#93c5fd');
			logBox.style.color = col;
			logBox.textContent = '[' + (st || 'info').toUpperCase() + '] ' + (msg || '');
		}

		function handleStartRes(r) {
			if (r && r.started === false) {
				setBannerLog('error', r.error === 'ota_locked' ? 'Đang có tiến trình OTA khác đang chạy — vui lòng đợi xong!' : (r.error || 'Không khởi chạy được OTA.'));
				return;
			}
			startPoll();
		}

		function startPoll() {
			if (pollTimer) clearInterval(pollTimer);
			var missCount = 0;
			pollTimer = setInterval(function() {
				if (!pane.isConnected) { clearInterval(pollTimer); pollTimer = null; return; }
				if (document.hidden) return;
				callOtaStatus().then(function(res) {
					missCount = 0;
					renderAll(res);
					var j = res && res.job || {};
					if (j.state === 'done' || j.state === 'error' || j.state === 'idle') {
						clearInterval(pollTimer);
						pollTimer = null;
					}
				}).catch(function() {
					missCount++;
					if (missCount >= 2) {
						setBannerLog('flashing', 'Router đang khởi động lại sau khi nạp Firmware — trang sẽ tự kết nối lại khi máy lên mạng...');
					}
				});
			}, 2500);
		}

		var cfgSynced = false, cfgDirty = false, curIntervalHours = 6;
		selMode.addEventListener('change', function() { cfgDirty = true; });
		inpTime.addEventListener('input', function() { cfgDirty = true; });
		chkTg.addEventListener('change', function() { cfgDirty = true; });
		chkMesh.addEventListener('change', function() { cfgDirty = true; });

		function renderAll(res) {
			if (!res) return;
			var cfg = res.config || {};
			var st  = res.state  || {};
			var app = st.app || {};
			var rom = st.rom || {};
			var job = res.job || {};

			if (cfg.check_interval_hours) curIntervalHours = parseInt(cfg.check_interval_hours, 10) || 6;
			if (!st.checked_at && !autoCheckDone) {
				autoCheckDone = true;
				callOtaCheck().then(function() { return callOtaStatus(); }).then(renderAll).catch(function(e) {
					setBannerLog('error', 'Không kiểm tra được manifest OTA từ GitHub: ' + String(e && e.message || e || 'Lỗi mạng'));
				});
			}

			if (!cfgSynced || !cfgDirty) {
				selMode.value = cfg.mode || 'manual';
				inpTime.value = cfg.night_time || '04:45';
				inpTime.disabled = (selMode.value === 'manual');
				chkTg.checked = (cfg.telegram_notify !== '0');
				chkMesh.checked = (cfg.auto_mesh_leaves !== '0');
				cfgSynced = true;
			}

			if (job.message) setBannerLog(job.state, job.message);
			if (!pollTimer && /^(starting|checking|downloading|verifying|installing|testing|app_pre|mesh_leaf|flashing)$/.test(job.state || '')) {
				startPoll();
			}

			var appNew = !!app.update_available;
			var romNew = !!rom.update_available;
			var curAppVer = app.current || res.app_version || '—';
			var latAppVer = app.latest || (app.ok === false ? ('Lỗi: ' + (app.error || 'chưa kiểm tra')) : 'Đang kiểm tra...');
			var curRomVer = rom.current_version || res.rom_version || '';
			var curRomSha = rom.current_sha || '';
			var latRomVer = rom.latest_version || '';
			var latRomSha = rom.latest_sha || '';

			statusBox.innerHTML = '';
			statusBox.appendChild(E('div', {
				style: 'padding:12px 16px; border-radius:9px; border:1px solid ' + ((appNew || romNew) ? '#f59e0b' : '#bbf7d0') + '; background:' + ((appNew || romNew) ? '#fffbeb' : '#f0fdf4') + '; display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:10px;'
			}, [
				E('div', {}, [
					E('div', { style: 'font-weight:800; font-size:14.5px; color:#1e293b;' }, [
						(appNew || romNew) ? '✨ Phát hiện bản cập nhật mới từ GitHub!' : '✅ Router đang chạy phiên bản mới nhất'
					]),
					E('div', { style: 'font-size:12.5px; color:#334155; margin-top:4px; font-weight:600;' }, [
						'App: ' + curAppVer + '  |  ROM Build: ' + (curRomVer || 'Chưa gắn tem OTA') + (curRomSha ? (' (' + curRomSha.slice(0, 7) + ')') : '')
					]),
					E('div', { style: 'font-size:12px; color:#64748b; margin-top:2px;' }, [
						'Máy: ' + (res.hostname || 'Router') + ' (' + (res.board_name || 'unknown') + ') · Trình gói: ' + (res.pkg_mgr || '?') + ' · RAM trống: ' + Math.round((res.mem_avail_kb || 0) / 1024) + ' MB'
					])
				]),
				E('div', { style: 'display:flex; gap:8px; flex-wrap:wrap;' }, [
					E('button', {
						class: 'btn cbi-button-action',
						click: function(ev) {
							var b = ev.currentTarget; b.disabled = true; b.textContent = '⏳ Đang kiểm tra...';
							callOtaCheck().then(function() { return callOtaStatus(); }).then(function(r) {
								b.disabled = false; b.textContent = '🔍 Kiểm tra bản mới';
								renderAll(r);
							}).catch(function(e) {
								b.disabled = false; b.textContent = '🔍 Kiểm tra bản mới';
								ui.addNotification(null, E('p', {}, [ '❌ Kiểm tra OTA thất bại: ' + String(e && e.message || e || 'Lỗi kết nối') ]), 'error');
							});
						}
					}, '🔍 Kiểm tra bản mới'),
					E('button', {
						class: 'btn',
						click: function(ev) {
							var b = ev.currentTarget; b.disabled = true; b.textContent = '⏳ Đang dò Mesh...';
							callOtaMeshCheck().then(function(mc) {
								b.disabled = false; b.textContent = '🌐 Quét Node Mesh';
								renderMeshBox(mc);
							}).catch(function(e) {
								b.disabled = false; b.textContent = '🌐 Quét Node Mesh';
								ui.addNotification(null, E('p', {}, [ '❌ Quét Node Mesh thất bại: ' + String(e && e.message || e || 'Lỗi RPC') ]), 'error');
							});
						}
					}, '🌐 Quét Node Mesh')
				])
			]));

			cardsRow.innerHTML = '';
			// Card 1: App Channel
			cardsRow.appendChild(E('div', { style: 'padding:15px; border-radius:10px; border:1px solid #e2e8f0; background:#f8fafc;' }, [
				E('div', { style: 'font-weight:800; font-size:14px; color:#0f172a; margin-bottom:8px;' }, '📦 Kênh 1: App Quản Trị (luci-app-doanduy-modem)'),
				E('div', { style: 'font-size:12.5px; color:#334155; line-height:1.75;' }, [
					E('div', {}, ['• Bản App đang chạy: ', E('b', { style: 'color:#0f172a;' }, [ curAppVer + ' (' + (res.pkg_mgr || 'apk/ipk') + ')' ])]),
					E('div', {}, ['• Bản App mới nhất (GitHub): ', E('b', { style: 'color:' + (appNew ? '#d97706' : '#16a34a') + ';' }, [ latAppVer + (app.tag ? (' · Tag ' + app.tag) : '') ])]),
					E('div', {}, ['• Gói cài (' + (res.pkg_mgr || 'apk/ipk') + '): ', E('span', { style: 'font-family:monospace; font-size:11.5px;' }, [ app.file ? (app.file + ' (' + fmtMB(app.size) + ')') : '—' ])]),
					E('div', {}, ['• SHA-256: ', E('span', { style: 'font-family:monospace; font-size:11.5px; color:#64748b;' }, [ shortSha(app.sha256) ])]),
					E('div', { style: 'color:#64748b; font-size:11.5px; margin-top:4px;' }, '⚡ Cập nhật nóng ~5 giây, KHÔNG reboot, giữ nguyên 5G/Mesh/Camera.')
				]),
				renderChangelogBox(app.changelog, app.published_at, '#2563eb'),
				E('div', { style: 'margin-top:10px; display:flex; gap:8px; flex-wrap:wrap;' }, [
					E('button', {
						class: 'btn cbi-button-apply',
						disabled: (!app.ok || !app.url) ? true : null,
						click: function() {
							setBannerLog('starting', 'Đang khởi chạy cập nhật App...');
							callOtaUpgradeApp(!appNew).then(handleStartRes).catch(function(e) { setBannerLog('error', String(e && e.message || e || 'Lỗi RPC OTA')); });
						}
					}, [ appNew ? ('⬆️ Cập nhật App lên ' + app.latest) : ('🔄 Cài lại App ' + (app.latest || curAppVer)) ])
				])
			]));

			// Card 2: ROM Channel
			var romBtnDisabled = (!rom.ok || !rom.image || !rom.url);
			cardsRow.appendChild(E('div', { style: 'padding:15px; border-radius:10px; border:1px solid #e2e8f0; background:#f8fafc;' }, [
				E('div', { style: 'font-weight:800; font-size:14px; color:#0f172a; margin-bottom:8px;' }, '💿 Kênh 2: Firmware ROM (Duydoan-IPQ-MDT)'),
				E('div', { style: 'font-size:12.5px; color:#334155; line-height:1.75;' }, [
					E('div', {}, ['• Nhóm ROM (nhánh): ', E('b', { style: 'color:#0f172a;' }, [ (rom.group || res.rom_group || 'Chưa gắn tem OTA') + ((rom.branch || res.rom_branch) ? (' (' + (rom.branch || res.rom_branch) + ' · ' + (rom.stack || res.rom_stack || 'std') + ')') : '') ])]),
					E('div', {}, ['• Mã build đang chạy: ', E('b', { style: 'color:#0f172a;' }, [ fmtRomBuild(curRomVer, curRomSha) ])]),
					E('div', {}, ['• Mã build mới nhất: ', E('b', { style: 'color:' + (romNew ? '#d97706' : '#16a34a') + ';' }, [ latRomVer ? fmtRomBuild(latRomVer, latRomSha) : (rom.blocked_reason || (rom.error || 'Đang kiểm tra...')) ])]),
					(latRomVer && rom.blocked_reason) ? E('div', { style: 'margin-top:4px; padding:5px 8px; border-radius:6px; background:#fef2f2; border:1px solid #fecaca; color:#b91c1c; font-size:11.5px; font-weight:700;' }, [ '⚠️ Cảnh báo tự động nạp: ' + rom.blocked_reason ]) : E('span'),
					E('div', {}, ['• Ảnh khớp board: ', E('span', { style: 'font-family:monospace; font-size:11.5px; word-break:break-all;' }, [ rom.image ? (rom.image + ' (' + fmtMB(rom.size) + ')') : '—' ])]),
					E('div', {}, ['• SHA-256: ', E('span', { style: 'font-family:monospace; font-size:11.5px; color:#64748b;' }, [ shortSha(rom.sha256) ])])
				]),
				renderChangelogBox(rom.changelog, rom.published_at, '#dc2626'),
				E('div', { style: 'margin-top:10px; display:flex; gap:8px; flex-wrap:wrap;' }, [
					E('button', {
						class: 'btn cbi-button-negative',
						disabled: romBtnDisabled ? true : null,
						click: function() {
							if (!confirm('Xác nhận nâng cấp ROM lên ' + (rom.latest_version || 'bản mới') + '?\nHệ thống sẽ kiểm tra SHA-256 + sysupgrade -T rồi khởi động lại (giữ nguyên cấu hình 5G/Mesh).')) return;
							setBannerLog('starting', 'Đang bắt đầu kiểm tra & nạp ROM...');
							callOtaUpgradeRom(!romNew).then(handleStartRes).catch(function(e) { setBannerLog('error', String(e && e.message || e || 'Lỗi RPC OTA')); });
						}
					}, [ romNew ? ('🚀 Nâng ROM lên ' + rom.latest_version) : ('💿 Nạp lại ROM ' + (rom.latest_version || '')) ])
				])
			]));
		}

		function renderMeshBox(mc) {
			meshBox.innerHTML = '';
			if (!mc || !Array.isArray(mc.peers) || mc.peers.length === 0) {
				meshBox.appendChild(E('div', { style: 'font-size:12.5px; color:#64748b; padding:8px 12px; background:#f8fafc; border-radius:8px; border:1px dashed #cbd5e1;' },
					'Không thấy Node Mesh phụ nào đang trực tuyến hoặc máy này đang chạy độc lập.'));
				return;
			}
			var rows = mc.peers.map(function(p) {
				var d = p.data || {};
				var rApp = (d.app && d.app.latest) ? (d.app.current + ' → ' + d.app.latest) : (d.error || '—');
				var rRom = (d.rom && d.rom.latest_version) ? (d.rom.current_version + ' → ' + d.rom.latest_version) : (d.error || '—');
				return E('tr', { class: 'tr' }, [
					E('td', { class: 'td' }, [E('b', {}, [ p.ip ])]),
					E('td', { class: 'td' }, [ d.board_name || '—' ]),
					E('td', { class: 'td' }, [ rApp ]),
					E('td', { class: 'td' }, [ rRom ])
				]);
			});
			meshBox.appendChild(E('div', { style: 'padding:12px 14px; border-radius:10px; border:1px solid #cbd5e1; background:#ffffff;' }, [
				E('div', { style: 'display:flex; justify-content:space-between; align-items:center; flex-wrap:wrap; gap:8px; margin-bottom:10px;' }, [
					E('strong', { style: 'color:#1e293b;' }, '🌐 Cụm Mesh (Nâng Node phụ trước → Router chính sau):'),
					E('div', { style: 'display:flex; gap:8px;' }, [
						E('button', { class: 'btn cbi-button-apply', click: function() { setBannerLog('starting', 'Đang nâng App toàn cụm Mesh...'); callOtaMeshUpgrade('app').then(handleStartRes).catch(function(e) { setBannerLog('error', String(e && e.message || e || 'Lỗi RPC OTA')); }); } }, '📦 Nâng App cả Mesh'),
						E('button', { class: 'btn cbi-button-negative', click: function() { if (!confirm('Nâng cấp ROM toàn cụm Mesh (Node phụ lên trước, Router chính lên sau)?')) return; setBannerLog('starting', 'Đang nâng ROM toàn cụm Mesh...'); callOtaMeshUpgrade('rom').then(handleStartRes).catch(function(e) { setBannerLog('error', String(e && e.message || e || 'Lỗi RPC OTA')); }); } }, '🚀 Nâng ROM cả Mesh')
					])
				]),
				E('table', { class: 'table' }, [
					E('tr', { class: 'tr cbi-section-table-titles' }, [
						E('th', { class: 'th' }, 'IP Node'),
						E('th', { class: 'th' }, 'Board'),
						E('th', { class: 'th' }, 'App OTA'),
						E('th', { class: 'th' }, 'ROM OTA')
					])
				].concat(rows))
			]));
		}

		var cfgPanel = E('div', { style: 'padding:14px 16px; border-radius:10px; border:1px solid #e2e8f0; background:#ffffff;' }, [
			E('div', { style: 'font-weight:800; font-size:14px; color:#1e293b; margin-bottom:10px;' }, '⚙️ Tùy Chọn Tự Động / Bấm Tay & Thông Báo'),
			E('div', { style: 'display:flex; flex-wrap:wrap; gap:14px; align-items:center;' }, [
				E('label', {}, ['Chế độ: ', selMode]),
				E('label', {}, ['Giờ chạy ban đêm: ', inpTime]),
				E('label', { style: 'display:inline-flex; gap:5px; align-items:center;' }, [chkTg, 'Báo Telegram khi có bản mới']),
				E('label', { style: 'display:inline-flex; gap:5px; align-items:center;' }, [chkMesh, 'Đồng bộ nâng Node Mesh phụ trước']),
				E('button', {
					class: 'btn cbi-button-save',
					click: function(ev) {
						if (selMode.value !== 'manual' && !/^([01]\d|2[0-3]):[0-5]\d$/.test((inpTime.value || '').trim())) { ui.addNotification(null, E('p', 'Giờ chạy ban đêm phải đúng dạng HH:MM (ví dụ 04:45)!'), 'error'); return; }
						var b = ev.currentTarget; b.disabled = true;
						callOtaSetConfig(selMode.value, (inpTime.value || '04:45').trim(), curIntervalHours, chkTg.checked ? '1' : '0', chkMesh.checked ? '1' : '0').then(function() {
							b.disabled = false;
							cfgDirty = false;
							ui.addNotification(null, E('p', 'Đã lưu cấu hình OTA!'), 'info');
						}).catch(function(e) {
							b.disabled = false;
							ui.addNotification(null, E('p', {}, [ '❌ Lưu cấu hình OTA thất bại: ' + String(e && e.message || e || 'Lỗi RPC') ]), 'error');
						});
					}
				}, '💾 Lưu Cấu Hình OTA')
			])
		]);

		var inpBackupFile = E('input', { type: 'file', accept: '.tar.gz,.tgz', style: 'display:none;' });
		inpBackupFile.addEventListener('change', function() {
			var f = inpBackupFile.files && inpBackupFile.files[0];
			inpBackupFile.value = '';
			if (!f) return;
			if (f.size > 4194304) { ui.addNotification(null, E('p', '❌ Tệp cấu hình DoanDuy vượt quá 4 MB!'), 'error'); return; }
			var reader = new FileReader();
			reader.onload = function() {
				var bytes = new Uint8Array(reader.result);
				var bin = '';
				for (var i = 0; i < bytes.length; i++) bin += String.fromCharCode(bytes[i]);
				var b64 = btoa(bin);
				setBannerLog('checking', 'Đang xem trước thay đổi tệp cấu hình (dry-run, chưa ghi đè)...');
				callOtaPreviewProfile(b64).then(function(pv) {
					if (!pv || !pv.ok) {
						var pErr = (pv && pv.message) || 'Tệp sao lưu không hợp lệ khi kiểm tra trước!';
						setBannerLog('error', pErr);
						ui.addNotification(null, E('p', {}, [ '❌ ' + pErr ]), 'error');
						return;
					}
					var changed = (pv.files || []).filter(function(it) { return it && it.status !== 'unchanged'; });
					var previewList = changed.slice(0, 8).map(function(it) {
						return (it.status === 'new' ? '+ ' : '~ ') + String(it.path || '');
					}).join('\n');
					if (changed.length > 8) previewList += '\n... và ' + (changed.length - 8) + ' tệp khác';
					var msg = 'Xem trước khôi phục DoanDuy (giữ nguyên 100% network/wireless/firewall):\n' +
						'Tổng: ' + (pv.total || 0) + ' tệp | Mới: ' + (pv.new_count || 0) + ' | Sửa đổi: ' + (pv.modified_count || 0) + ' | Giữ nguyên: ' + (pv.unchanged_count || 0) +
						(previewList ? ('\n\nTệp thay đổi:\n' + previewList) : '\n\nKhông có tệp nào thay đổi.') +
						'\n\nXác nhận ghi áp dụng ngay?';
					if (!confirm(msg)) {
						setBannerLog('idle', 'Đã hủy khôi phục sau khi xem trước.');
						return;
					}
					setBannerLog('installing', 'Đang khôi phục cấu hình DoanDuy an toàn...');
					return callOtaImportProfile(b64).then(function(r) {
						if (r && r.ok) {
							setBannerLog('done', r.message || 'Khôi phục thành công!');
							ui.addNotification(null, E('p', {}, [ '✅ ' + (r.message || 'Đã khôi phục cấu hình DoanDuy!') ]), 'info');
						} else {
							setBannerLog('error', (r && r.message) || 'Khôi phục thất bại!');
							ui.addNotification(null, E('p', {}, [ '❌ ' + ((r && r.message) || 'Khôi phục thất bại!') ]), 'error');
						}
					});
				}).catch(function(e) {
					setBannerLog('error', String(e && e.message || e || 'Lỗi RPC xem trước / khôi phục'));
				});
			};
			reader.readAsArrayBuffer(f);
		});

		var preflightBox = E('div', { style: 'display:none; margin-top:10px; padding:10px 12px; border-radius:8px; background:#ffffff; border:1px solid #cbd5e1; font-size:12px; color:#1e293b; line-height:1.5;' }, []);

		var backupPanel = E('div', { style: 'margin-top:14px; padding:14px 16px; border-radius:10px; border:1px solid #bfdbfe; background:#eff6ff;' }, [
			E('div', { style: 'font-weight:800; font-size:14px; color:#1e3a8a; margin-bottom:6px;' }, '🧳 Sao Lưu / Khôi Phục Riêng Cấu Hình DoanDuy (An Toàn Khi Đổi Nhánh / Bỏ Keep Settings)'),
			E('div', { style: 'font-size:12px; color:#334155; margin-bottom:10px;' }, 'Chỉ nén cấu hình SmartHome, Camera, Telegram, SMS, Multi-WAN, Mesh & AdShield — LOẠI TRỪ network/wireless/firewall để nạp ROM sạch giữa K6.12 ↔ K6.18 vẫn khôi phục trong 3 giây. Tự động xem trước thay đổi trước khi ghi đè & tự gửi bản sao lưu ra Telegram trước khi nạp ROM OTA.'),
			E('div', { style: 'display:flex; gap:10px; flex-wrap:wrap; align-items:center;' }, [
				E('button', {
					class: 'btn cbi-button-action',
					click: function(ev) {
						var b = ev.currentTarget; b.disabled = true; b.textContent = '⏳ Đang nén...';
						callOtaExportProfile().then(function(r) {
							b.disabled = false; b.textContent = '💾 Tải Bản Sao Lưu DoanDuy (.tar.gz)';
							if (!r || !r.ok || !r.b64) {
								ui.addNotification(null, E('p', {}, [ '❌ ' + ((r && r.message) || 'Xuất sao lưu thất bại!') ]), 'error');
								return;
							}
							var raw = atob(r.b64);
							var arr = new Uint8Array(raw.length);
							for (var i = 0; i < raw.length; i++) arr[i] = raw.charCodeAt(i);
							var blob = new Blob([arr], { type: 'application/gzip' });
							var a = document.createElement('a');
							a.href = URL.createObjectURL(blob);
							a.download = r.filename || 'doanduy-profile.tar.gz';
							document.body.appendChild(a); a.click(); document.body.removeChild(a);
							setTimeout(function() { URL.revokeObjectURL(a.href); }, 5000);
							ui.addNotification(null, E('p', {}, [ '✅ Đã tải bản sao lưu ' + (r.filename || '') + ' (' + Math.round((r.size || 0) / 1024) + ' KB)!' ]), 'info');
						}).catch(function(e) {
							b.disabled = false; b.textContent = '💾 Tải Bản Sao Lưu DoanDuy (.tar.gz)';
							ui.addNotification(null, E('p', {}, [ '❌ Lỗi xuất sao lưu: ' + String(e && e.message || e) ]), 'error');
						});
					}
				}, '💾 Tải Bản Sao Lưu DoanDuy (.tar.gz)'),
				E('button', {
					class: 'btn',
					click: function() { inpBackupFile.click(); }
				}, '📥 Khôi Phục Từ Tệp (.tar.gz)'),
				E('button', {
					class: 'btn',
					click: function(ev) {
						var b = ev.currentTarget; b.disabled = true; b.textContent = '⏳ Đang kiểm tra...';
						callOtaPreflightRom().then(function(pf) {
							b.disabled = false; b.textContent = '🛡️ Kiểm Tra An Toàn Trước Nạp ROM';
							preflightBox.style.display = 'block';
							if (!pf || !pf.ok) {
								preflightBox.textContent = '❌ Không đọc được trạng thái kiểm tra an toàn trước nạp ROM.';
								return;
							}
							var bMap = {
								'ota_locked': 'Đang có tiến trình OTA khác chạy',
								'custom_rom_protected': 'ROM tùy biến Modular/LuCI-Builder (chặn đè ROM stock)',
								'overlay_readonly': 'Phân vùng /overlay đang Read-Only!',
								'insufficient_tmp_or_ram': 'Không đủ RAM hoặc /tmp trống để tải ROM',
								'no_ota_stamp': 'Chưa xác định được nhóm ROM (/etc/doanduy_ota)'
							};
							var blkTxt = (pf.blockers && pf.blockers !== 'none')
								? String(pf.blockers).split(',').map(function(k) { return bMap[k] || k; }).join('; ')
								: '0 cảnh báo chặn';
							var ovTxt = (pf.overlay_rw ? 'RW' : 'RO') + (pf.overlay_free_kb >= 0 ? (' · trống ' + Math.round(pf.overlay_free_kb / 1024) + ' MB') : '');
							var csTxt = (pf.cross_stack && pf.cross_stack !== 'none') ? ('⚠️ ' + pf.cross_stack + ' (tự sao lưu pre_cross_stack.bak)') : 'Cùng driver Wi-Fi';
							preflightBox.textContent = '';
							preflightBox.appendChild(E('div', { style: 'font-weight:800; color:' + (pf.ready ? '#166534' : '#9a3412') + ';' }, [
								pf.ready ? '✅ Sẵn sàng nạp ROM an toàn (offline preflight)' : ('⚠️ Bị chặn trước nạp: ' + blkTxt)
							]));
							preflightBox.appendChild(E('div', {}, [
								'• Board: ' + (pf.board || '?') + ' | Phân vùng: ' + (pf.layout || '?') + ' | Wi-Fi: ' + csTxt
							]));
							preflightBox.appendChild(E('div', {}, [
								'• /overlay: ' + ovTxt + ' | /tmp: ' + Math.round((pf.tmp_free_kb || 0) / 1024) + '/' + Math.round((pf.required_tmp_kb || 0) / 1024) + ' MB | RAM trống: ' + Math.round((pf.ram_avail_kb || 0) / 1024) + '/' + Math.round((pf.required_ram_kb || 0) / 1024) + ' MB'
							]));
						}).catch(function(e) {
							b.disabled = false; b.textContent = '🛡️ Kiểm Tra An Toàn Trước Nạp ROM';
							preflightBox.style.display = 'block';
							preflightBox.textContent = '❌ Lỗi kiểm tra trước nạp: ' + String(e && e.message || e);
						});
					}
				}, '🛡️ Kiểm Tra An Toàn Trước Nạp ROM'),
				inpBackupFile
			]),
			preflightBox
		]);

		var pane = E('div', { class: 'cbi-section', style: 'display:none; padding:18px 20px; background:#ffffff; border-radius:10px; border:1px solid #e2e8f0;' }, [
			E('h3', { style: 'margin:0 0 12px 0; font-size:17.5px; font-weight:800; color:#1e293b;' }, '🔄 Cập Nhật Hệ Thống OTA (App & Firmware ROM)'),
			statusBox,
			healthBox,
			logBox,
			cardsRow,
			meshBox,
			cfgPanel,
			backupPanel
		]);

		function loadOtaStatus() {
			callOtaStatus().then(renderAll).catch(function(e) {
				statusBox.innerHTML = '';
				statusBox.appendChild(E('div', { style: 'padding:12px 14px; border-radius:8px; background:#fef2f2; border:1px solid #fecaca; color:#991b1b; font-size:12.5px; font-weight:700;' }, [
					'❌ Không tải được trạng thái OTA (' + String(e && e.message || e || 'Lỗi RPCD') + '). Hãy tải lại trang hoặc kiểm tra quyền RPCD.'
				]));
			});
		}
		pane._onShow = function() { loadOtaStatus(); loadHealth(); };
		return pane;
	}
});
