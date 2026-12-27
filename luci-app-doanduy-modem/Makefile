#
# Copyright (C) 2026 DOANDUY <doanduy09@gmail.com>
#
# This is free software, licensed under the GNU General Public License v3.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-doanduy-modem
PKG_VERSION:=2.9.0
PKG_RELEASE:=228

PKG_LICENSE:=GPL-3.0-or-later
PKG_MAINTAINER:=DOANDUY <doanduy09@gmail.com>

LUCI_TITLE:=Quản Trị Modem 5G PCIe & USB, Multi-WAN Gộp Băng Thông, Auto-Mesh, SMS & AI Sentinel
# OpenWrt 24.10 requires coreutils to be selected before coreutils-timeout is available.
LUCI_DEPENDS:=+luci-base +rpcd +rpcd-mod-iwinfo +ubus +jsonfilter +curl +ca-bundle +lua +lua-cjson +luci-lib-nixio +coreutils +coreutils-timeout +coreutils-stat +flock +iw +conntrack +usign +(!PACKAGE_iwinfo-ucode):iwinfo +(!PACKAGE_ip-full):ip-tiny +(!PACKAGE_nftables-nojson):nftables-json +uqmi +umbim +comgt +sms-tool +atinout +PACKAGE_luci-base:ucode +PACKAGE_luci-base:ucode-mod-fs +PACKAGE_luci-base:ucode-mod-uci +PACKAGE_luci-base:coreutils-base64 +PACKAGE_luci-base:coreutils-stty +PACKAGE_luci-base:iputils-arping +PACKAGE_luci-base:ip-bridge +PACKAGE_luci-base:tc-tiny +PACKAGE_firewall4:kmod-nft-bridge +PACKAGE_firewall4:kmod-gre +PACKAGE_firewall4:kmod-sched-cake +USB_SUPPORT:kmod-usb-acm +USB_SUPPORT:kmod-usb-net-qmi-wwan +USB_SUPPORT:kmod-usb-net-cdc-mbim +USB_SUPPORT:kmod-usb-serial-option +USB_SUPPORT:kmod-usb-net-cdc-ncm +USB_SUPPORT:kmod-usb-net-rndis
LUCI_DEPENDS+=@!PACKAGE_qmodem @!PACKAGE_luci-app-qmodem @!PACKAGE_luci-app-qmodem-next @!PACKAGE_quectel-cm-5g @!PACKAGE_quectel_CM_5G_M @!PACKAGE_quectel-CM-5G-M
# New OpenWrt trees make evdev conditional on the input-support feature.
# Keep the LuCI package selectable even when a board does not enable that feature.
ifeq ($(shell grep -qx 'define Package/input-support' '$(TOPDIR)/package/system/hardware-support/Makefile' 2>/dev/null && echo y),y)
LUCI_DEPENDS+=+PACKAGE_input-support:kmod-input-evdev
else
LUCI_DEPENDS+=+kmod-input-evdev
endif
LUCI_PKGARCH:=all

define Package/$(PKG_NAME)/conffiles
/etc/config/doanduy_mwan
/etc/config/doanduy_access
/etc/config/doanduy_ota
/etc/config/doanduy_5g_stash
/etc/doanduy_mwan.slots
/etc/doanduy_mwan.usage
/etc/doanduy_mwan_banking_paths
/etc/config/doanduy_mesh
/etc/config/doanduy_mesh_peer_map
/etc/config/doanduy_mesh_orig_wifi.json
/etc/config/doanduy_mesh_orig_net.json
/etc/config/doanduy_mesh_orig_dhcp.json
/etc/config/doanduy_mesh_paused_aps
/etc/config/doanduy_mesh_ap_roam_snap
/etc/config/doanduy_mesh_saved_svc
/etc/config/doanduy_mesh_wired_wan
/etc/config/doanduy_smarthome.json
/etc/config/doanduy_smarthome_keys.json
/etc/duytv_s06_config.json
/etc/config/camera
/etc/config/cctv_bot
/etc/config/sentinel_bots.json
/etc/config/sentinel_cameras.conf
/etc/config/allowed_iccids.dat
/etc/config/default_sim_iccid
/etc/config/doanduy_vault
/etc/config/doanduy_vault_multi.json
/etc/config/telegram_bot.conf
/etc/config/original_imei.dat
/etc/config/doanduy_at_pins.dat
/etc/config/.custom_at_port_owner
/etc/config/adshield_status
/etc/config/adshield_family
/etc/config/adshield_custom.conf
/etc/config/clean_dns.conf
/etc/config/clean_dns.disabled
/etc/config/sms_custom_time.dat
/etc/config/sms_renew_package.dat
/etc/config/sms_renew_dest.dat
/etc/config/sms_schedule_state.dat
/etc/config/doanduy_sms_tx_ledger
/etc/config/doanduy_sms_tg_mirror
/etc/config/sms_roll_history.dat
/etc/config/sim_last_sent.dat
/etc/config/tailscale_authkey
/etc/config/tailscale_hostname
/etc/config/tailscale_disabled
/etc/config/tailscale_ip
/etc/config/tailscale_subnet
/etc/config/gemini_api.key
/etc/sysctl.d/99-zz-doanduy-opt.conf
/etc/custom_ttl.dat
/etc/config/emergency_phone.dat
/etc/dropbear/duytv_tunnel_id
/etc/config/doanduy_pwr_obligations
/etc/config/doanduy_apn_cache.dat
endef

define Package/$(PKG_NAME)/postinst
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh postinst "$$@"
exit 0
endef

define Package/$(PKG_NAME)/prerm
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh prerm "$$@"
exit 0
endef

include $(TOPDIR)/feeds/luci/luci.mk

# call BuildPackage - OpenWrt buildroot signature
