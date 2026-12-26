// [VERIFIED-GOLDEN: part4-luci-proto-duydoan5g | 2026-11-26 | DO NOT MODIFY UNLESS TARGETED]
'use strict';
'require rpc';
'require form';
'require uci';
'require network';

network.registerPatternVirtual(/^duydoan5g-.+$/);
network.registerErrorCode('NO_DEVICE', _('Không tìm thấy thiết bị modem 5G/LTE'));
network.registerErrorCode('NO_IP', _('Không nhận được địa chỉ IP từ mạng di động'));
network.registerErrorCode('CALL_FAILED', _('Quay số mạng di động thất bại'));

if (typeof L !== 'undefined' && L.env && Array.isArray(L.env.requestpath) &&
    L.env.requestpath.join('/') === 'admin/network/network' && typeof L.require === 'function') {
	L.require('doanduy.net_ifaces_clean').catch(function() {});
}

return network.registerProtocol('duydoan5g', {
	getI18n: function() {
		return _('DuyDoan 5G/LTE Cellular (PCIe/USB)');
	},

	_getPinnedNetdev: function() {
		let pin = null;
		if (typeof this.get === 'function')
			pin = this.get('device') || this.get('ifname');
		if (!pin && typeof uci !== 'undefined' && uci && typeof uci.get === 'function') {
			let sid = (typeof this.getName === 'function') ? this.getName() : this.sid;
			if (sid)
				pin = uci.get('network', sid, 'device') || uci.get('network', sid, 'ifname');
		}
		if (typeof pin !== 'string')
			return null;
		pin = pin.trim();
		if (!pin || pin.toLowerCase() === 'auto')
			return null;
		if (/^(usb:|pci:|\/dev\/)/i.test(pin))
			return null;
		if (!/^[A-Za-z0-9_.-]+$/.test(pin))
			return null;
		return pin;
	},

	getIfname: function() {
		let l3 = this._ubus('l3_device');
		if (typeof l3 === 'string' && l3.trim())
			return l3.trim();
		return this._getPinnedNetdev();
	},

	getDevice: function() {
		let dev = this.getL3Device() || this.getL2Device();
		if (dev)
			return dev;
		let ifname = this.getIfname();
		return ifname ? network.instantiateDevice(ifname, this) : null;
	},

	getPackageName: function() {
		return null;
	},

	isFloating: function() {
		return true;
	},

	isVirtual: function() {
		return false;
	},

	getDevices: function() {
		return null;
	},

	containsDevice: function(ifname) {
		let myIfname = this.getIfname();
		if (!myIfname)
			return false;
		let target = network.getIfnameOf(ifname);
		return Boolean(target && target == myIfname);
	},

	renderFormOptions: function(s) {
		let dev = this.getL3Device() || this.getDevice(), o;

		o = s.taboption('general', form.Value, 'apn', _('Điểm truy cập APN (Mặc định: v-internet)'));
		o.placeholder = 'v-internet';
		o.default = 'v-internet';
		o.rmempty = false;

		o = s.taboption('general', form.Value, 'pincode', _('Mã PIN SIM'));
		o.password = true;
		o.rmempty = true;

		o = s.taboption('general', form.ListValue, 'auth', _('Xác thực PAP/CHAP'));
		o.value('none', _('Không (Mặc định)'));
		o.value('pap', 'PAP');
		o.value('chap', 'CHAP');
		o.value('both', _('PAP/CHAP/MSCHAPv2'));
		o.default = 'none';
		o.rmempty = true;

		o = s.taboption('general', form.Value, 'username', _('Tên đăng nhập APN'));
		o.depends('auth', 'pap');
		o.depends('auth', 'chap');
		o.depends('auth', 'both');
		o.rmempty = true;

		o = s.taboption('general', form.Value, 'password', _('Mật khẩu APN'));
		o.password = true;
		o.depends('auth', 'pap');
		o.depends('auth', 'chap');
		o.depends('auth', 'both');
		o.rmempty = true;

		o = s.taboption('advanced', form.ListValue, 'pdptype', _('Giao thức PDP'));
		o.value('ipv4v6', _('IPv4/IPv6 Dual-Stack'));
		o.value('ip', _('IPv4 Only'));
		o.value('ipv6', _('IPv6 Only'));
		o.default = 'ipv4v6';
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'mtu', _('MTU'));
		o.datatype = 'range(1280,1500)';
		o.placeholder = '1460';
		o.default = '1460';
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'metric', _('Độ ưu tiên Gateway (Metric)'));
		o.datatype = 'uinteger';
		o.placeholder = '10';
		o.default = '10';
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'pdp_index', _('PDP Context ID (Tùy chọn)'));
		o.datatype = 'uinteger';
		o.placeholder = 'Auto';
		o.rmempty = true;

		o = s.taboption('advanced', form.Flag, 'force_apn', _('Ép đặt lại APN (Telit / QMI nghiêm ngặt)'));
		o.default = '0';
		o.rmempty = true;

		o = s.taboption('advanced', form.ListValue, 'wwan_proto', _('Chuẩn giao thức Card WWAN (lsusb)'));
		o.value('auto', _('Tự động quét lsusb & áp đúng chuẩn theo Card (Khuyên dùng)'));
		o.value('mbim', _('Ưu tiên MBIM (4G/5G CDC-MBIM / Sierra / Dell / Fibocom)'));
		o.value('xmm', _('Ưu tiên Intel XMM (Fibocom L860-GL / L850-GL / L830-EB NCM+ACM)'));
		o.value('dhcp', _('Ưu tiên DHCP / ECM / RNDIS / HiLink (4G USB Ethernet)'));
		o.value('qmi', _('Ưu tiên QMI (Qualcomm QMI / GobiNet / MHI)'));
		o.default = 'auto';
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'device', _('Thiết bị Modem cố định (Tùy chọn đa modem)'));
		o.placeholder = 'Auto / wwan0 / usb:1-2 / pci:0000:01:00.0 / /dev/cdc-wdm0';
		o.description = _('Khi cố định thiết bị, trình quay số sẽ đợi đúng card được chọn. Lưu ý: chế độ ECM/RNDIS DHCP chỉ dùng tên netdev (wwan0/usb0/wan0) hoặc khe usb:/pci:, không dùng /dev/*.');
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'qmap_mux', _('QMAP Multiplex ID (Tùy chọn Multi-PDN: 1–16)'));
		o.datatype = 'range(1,16)';
		o.placeholder = 'Tắt (Mặc định)';
		o.description = _('Bật QMAP/rmnet đa PDN trên cùng 1 modem QMI/MHI (1–16). Để trống để dùng chế độ Raw-IP tiêu chuẩn.');
		o.rmempty = true;

		o = s.taboption('advanced', form.Flag, 'auto_apn', _('Tự động dò APN dự phòng (Smart APN)'));
		o.description = _('Cho phép thử APN theo MCC/MNC/SPN, APN gốc CID 1 và APN mặc định mạng nếu APN rỗng hoặc bị từ chối. Tắt nếu dùng APN riêng doanh nghiệp.');
		o.default = '0';
		o.rmempty = true;

		o = s.taboption('advanced', form.ListValue, 'passthrough_mode', _('Chế độ Bridge / IP Passthrough (D2 Cô lập)'));
		o.value('off', _('Tắt — Chế độ Router thường (Mặc định)'));
		o.value('dedicated_bridge', _('Dedicated Bridge (Chỉ cổng Ethernet riêng biệt, KHÔNG đụng br-lan/Mesh/Multi-WAN)'));
		o.default = 'off';
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'passthrough_port', _('Cổng vật lý Dedicated Bridge'));
		o.depends('passthrough_mode', 'dedicated_bridge');
		o.placeholder = 'eth2 / lan4';
		o.description = _('Chỉ chấp nhận cổng Ethernet rời chưa thuộc br-lan, Auto-Mesh hoặc Multi-WAN.');
		o.rmempty = true;

		o = s.taboption('advanced', form.Value, 'passthrough_mgmt_ip', _('IP quản trị cô lập tùy chọn (CIDR)'));
		o.depends('passthrough_mode', 'dedicated_bridge');
		o.placeholder = '192.168.225.1/30';
		o.rmempty = true;
	}
});
// [/VERIFIED-GOLDEN]
