// [VERIFIED-GOLDEN: part4-luci-overview-11-modem | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
'use strict';
'require baseclass';
'require rpc';

var callCapabilities = rpc.declare({
	object: 'doanduy.ota',
	method: 'capabilities'
});
var callModemInfo = rpc.declare({
	object: 'modem_ctrl',
	method: 'info'
});
var callOtaQuick = rpc.declare({
	object: 'doanduy.ota',
	method: 'status'
});
var callOptStatus = rpc.declare({
	object: 'doanduy.opt',
	method: 'status'
});

function renderHwAccelCell(opt) {
	var o = opt || {},
	    engine = String(o.hw_accel_engine || 'CPU Software Path'),
	    isActive = !!o.hw_accel_active,
	    isPaused = engine.indexOf('Tạm nhường') !== -1,
	    badgeText = isActive ? 'ĐANG BẬT' : (isPaused ? 'TẠM NHƯỜNG' : 'PHẦN MỀM'),
	    badgeColor = isActive ? '#16a34a' : (isPaused ? '#d97706' : '#64748b'),
	    parts = [];

	if (o.hw_accel_ppe_num > 0) {
		if (o.hw_accel_flows_known === false)
			parts.push('%d PPE: bộ đếm không sẵn có'.format(o.hw_accel_ppe_num));
		else
			parts.push('%d PPE: %d luồng BIND'.format(o.hw_accel_ppe_num, o.hw_accel_flows || 0));
	}
	else if (o.nss_ecm || (o.ecm_loaded && isActive)) {
		var v4Known = (typeof o.ecm_accelerated_ipv4 === 'number' && o.ecm_accelerated_ipv4 >= 0),
		    v6Known = (typeof o.ecm_accelerated_ipv6 === 'number' && o.ecm_accelerated_ipv6 >= 0);
		if (v4Known && v6Known)
			parts.push('NSS tăng tốc: %d luồng (IPv4: %d, IPv6: %d)'.format(o.ecm_accelerated_ipv4 + o.ecm_accelerated_ipv6, o.ecm_accelerated_ipv4, o.ecm_accelerated_ipv6));
		else if (v4Known)
			parts.push('NSS tăng tốc: IPv4 %d luồng (IPv6: không sẵn có)'.format(o.ecm_accelerated_ipv4));
		else if (v6Known)
			parts.push('NSS tăng tốc: IPv6 %d luồng (IPv4: không sẵn có)'.format(o.ecm_accelerated_ipv6));
		else
			parts.push('Bộ đếm NSS: không sẵn có');
		if (typeof o.ecm_connections === 'number' && o.ecm_connections >= 0)
			parts.push('ECM theo dõi: %d'.format(o.ecm_connections));
		if (o.wan_driver) {
			var rpsStr = String(o.wan_rps_mask || '');
			parts.push('WAN: %s%s'.format(String(o.wan_driver), /[1-9a-fA-F]/.test(rpsStr) ? ' (RPS 0x' + rpsStr + ')' : ''));
		}
	}
	else if (isActive) {
		var isSwOnly = (o.offload_mode === 'fw4_sw' || /Software Flow Offload/i.test(engine));
		if (o.hw_accel_flows_known === false)
			parts.push(isSwOnly ? 'Bộ đếm luồng: không sẵn có' : 'Bộ đếm phần cứng: không sẵn có');
		else
			parts.push((isSwOnly ? '%d luồng offload phần mềm' : '%d luồng phần cứng').format(o.hw_accel_flows || 0));
	}

	if (o.hw_accel_ext_devs)
		parts.push('Giao diện: ' + String(o.hw_accel_ext_devs));
	if (o.tcp_cc)
		parts.push('TCP ' + String(o.tcp_cc).toUpperCase());

	return E('td', { 'class': 'td left' }, [
		E('span', {
			'style': 'display:inline-block;padding:2px 7px;margin-right:8px;border-radius:10px;font-size:11px;font-weight:700;color:#fff;background:%s;'.format(badgeColor)
		}, [ badgeText ]),
		E('span', { 'style': 'font-weight:600;' }, [ engine ]),
		parts.length ? E('span', { 'style': 'opacity:0.85;' }, [ ' • ' + parts.join(' • ') ]) : ''
	]);
}

function progressbar(value, max, min, unit) {
	var val = parseInt(value, 10) || 0,
	    mx = parseInt(max, 10) || 100,
	    mn = parseInt(min, 10) || 0,
	    u = unit || '%',
	    span = (mx - mn) > 0 ? (mx - mn) : 100,
	    pct = Math.min(100, Math.max(0, Math.floor((100 / span) * (val - mn)))),
	    color = (pct >= 60) ? '#16a34a' : (pct >= 30 ? '#d97706' : '#dc2626');

	return E('div', {
		'class': 'cbi-progressbar',
		'title': '%s / %s%s (%d%%)'.format(val, mx, u, pct)
	}, E('div', {
		'style': 'width:%.2f%%; background:%s;'.format(pct, color)
	}));
}

return baseclass.extend({
	title: _('Thông tin Modem'),

	load: function() {
		return L.resolveDefault(callCapabilities(), {}).then(function(caps) {
			var wantModem = !(caps && caps.modem_ctrl === false);
			return Promise.all([
				wantModem ? L.resolveDefault(callModemInfo(), {}) : Promise.resolve({}),
				L.resolveDefault(callOtaQuick(), {}),
				L.resolveDefault(callOptStatus(), {}),
				Promise.resolve(caps || {})
			]);
		});
	},

	render: function(data) {
		var table = E('table', { 'class': 'table' });
		try {
			var infos = (data && data[0] && Array.isArray(data[0].info)) ? data[0].info : [];
			var optSt = (data && data[2]) ? data[2] : {};
			var caps = (data && data[3]) ? data[3] : {};
			var hasRows = false;

			if (optSt && (optSt.hw_accel_engine || optSt.offload_mode)) {
				table.appendChild(E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td left', 'width': '33%' }, [ _('Tăng tốc phần cứng') ]),
					renderHwAccelCell(optSt)
				]));
				hasRows = true;

				if (typeof document !== 'undefined' && typeof requestAnimationFrame === 'function') {
					requestAnimationFrame(function() {
						var sysTbls = document.querySelectorAll('#view .cbi-section table.table');
						var sysTbl = null;
						for (var k = 0; k < sysTbls.length; k++) {
							if (sysTbls[k] !== table) { sysTbl = sysTbls[k]; break; }
						}
						if (!sysTbl) return;
						var existing = document.getElementById('doanduy-hw-accel-row');
						var rowNode = E('tr', { 'class': 'tr', 'id': 'doanduy-hw-accel-row' }, [
							E('td', { 'class': 'td left', 'width': '33%' }, [ _('Tăng tốc phần cứng') ]),
							renderHwAccelCell(optSt)
						]);
						if (existing && existing.parentNode) {
							existing.parentNode.replaceChild(rowNode, existing);
						} else {
							sysTbl.appendChild(rowNode);
						}
					});
				}
			}

			for (var idx = 0; idx < infos.length; idx++) {
				var modemObj = infos[idx];
				var items = (modemObj && Array.isArray(modemObj.modem_info)) ? modemObj.modem_info : [];
				if (!items.length)
					continue;

				if (infos.length > 1) {
					table.appendChild(E('tr', { 'class': 'tr cbi-section-table-titles' }, [
						E('th', { 'class': 'th left', 'colspan': '2' }, [ _('Modem #%d').format(idx + 1) ])
					]));
				}

				for (var j = 0; j < items.length; j++) {
					var entry = items[j];
					if (!entry || entry.value == null || entry.value === '')
						continue;

					var label = entry.extra_info
						? '%s (%s)'.format(_(entry.full_name || ''), entry.extra_info)
						: _(entry.full_name || '');

					var valNode;
					if (entry.type === 'progress_bar') {
						valNode = E('td', { 'class': 'td left' }, [
							progressbar(entry.value, entry.max_value, entry.min_value, entry.unit)
						]);
					} else {
						valNode = E('td', { 'class': 'td left', 'style': 'font-weight: 600;' }, [
							String(entry.value)
						]);
					}

					table.appendChild(E('tr', { 'class': 'tr' }, [
						E('td', { 'class': 'td left', 'width': '33%' }, [ label ]),
						valNode
					]));
					hasRows = true;
				}
			}

			var otaSt = (data && data[1] && data[1].state) ? data[1].state : {};
			var appUp = otaSt.app && otaSt.app.update_available ? ('App ' + otaSt.app.latest) : '';
			var romUp = otaSt.rom && otaSt.rom.update_available ? ('ROM ' + otaSt.rom.latest_version) : '';
			if (appUp || romUp) {
				table.appendChild(E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td left', 'width': '33%' }, [ _('Cập nhật OTA') ]),
					E('td', { 'class': 'td left', 'style': 'font-weight:700; color:#b45309;' }, [
						'🔔 Có bản mới: ' + [appUp, romUp].filter(Boolean).join(' • ') + ' ',
						E('a', { 'href': L.url('admin/modem/control') }, _('Mở Modem/OTA'))
					])
				]));
				hasRows = true;
			}
			if (!hasRows) {
				var emptyMsg = (caps && caps.modem_ctrl === false)
					? _('Chế độ Mesh-First (Không cài mô-đun Modem 5G)')
					: _('Chưa phát hiện thiết bị Modem 4G/5G');
				table.appendChild(E('tr', { 'class': 'tr' }, [
					E('td', { 'class': 'td left', 'width': '100%' }, [ emptyMsg ])
				]));
			}
			return table;
		} catch (e) {
			table.appendChild(E('tr', { 'class': 'tr' }, [
				E('td', { 'class': 'td left', 'width': '100%' }, [ _('Chưa phát hiện thiết bị Modem 4G/5G') ])
			]));
			return table;
		}
	}
});
// [/VERIFIED-GOLDEN]
