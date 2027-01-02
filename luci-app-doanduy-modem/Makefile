#
# Copyright (C) 2026 DOANDUY <doanduy09@gmail.com>
#
# This is free software, licensed under the GNU General Public License v3.
#

include $(TOPDIR)/rules.mk

PKG_NAME:=luci-app-doanduy-modem
PKG_VERSION:=3.0.0
PKG_RELEASE:=13

PKG_LICENSE:=GPL-3.0-or-later
PKG_MAINTAINER:=DOANDUY <doanduy09@gmail.com>

# New OpenWrt trees make evdev conditional on the input-support feature.
# Keep the package selectable even when a board does not enable that feature.
ifeq ($(shell grep -qx 'define Package/input-support' '$(TOPDIR)/package/system/hardware-support/Makefile' 2>/dev/null && echo y),y)
DD_EVDEV_DEP:=+PACKAGE_input-support:kmod-input-evdev
else
DD_EVDEV_DEP:=+kmod-input-evdev
endif

ifeq ($(DOANDUY_MONOLITH_BUILD),1)

LUCI_TITLE:=Quản Trị Modem 5G PCIe & USB, Multi-WAN Gộp Băng Thông, Auto-Mesh, SMS & AI Sentinel
# OpenWrt 24.10 requires coreutils to be selected before coreutils-timeout is available.
LUCI_DEPENDS:=+luci-base +rpcd +rpcd-mod-iwinfo +ubus +jsonfilter +curl +ca-bundle +lua +lua-cjson +luci-lib-nixio +coreutils +coreutils-timeout +coreutils-stat +flock +iw +conntrack +usign +(!PACKAGE_iwinfo-ucode):iwinfo +(!PACKAGE_ip-full):ip-tiny +(!PACKAGE_nftables-nojson):nftables-json +uqmi +umbim +comgt +sms-tool +atinout +usb-modeswitch +PACKAGE_luci-base:ucode +PACKAGE_luci-base:ucode-mod-fs +PACKAGE_luci-base:ucode-mod-uci +PACKAGE_luci-base:coreutils-base64 +PACKAGE_luci-base:coreutils-stty +PACKAGE_luci-base:iputils-arping +PACKAGE_luci-base:ip-bridge +PACKAGE_luci-base:tc-tiny +PACKAGE_firewall4:kmod-nft-bridge +PACKAGE_firewall4:kmod-gre +PACKAGE_firewall4:kmod-sched-cake +USB_SUPPORT:kmod-usb-acm +USB_SUPPORT:kmod-usb-net-qmi-wwan +USB_SUPPORT:kmod-usb-net-cdc-mbim +USB_SUPPORT:kmod-usb-serial-option +USB_SUPPORT:kmod-usb-serial-wwan +USB_SUPPORT:kmod-usb-net-cdc-ncm +USB_SUPPORT:kmod-usb-net-rndis
LUCI_DEPENDS+=@!PACKAGE_qmodem @!PACKAGE_luci-app-qmodem @!PACKAGE_luci-app-qmodem-next @!PACKAGE_quectel-cm-5g @!PACKAGE_quectel_CM_5G_M @!PACKAGE_quectel-CM-5G-M
LUCI_DEPENDS+=$(DD_EVDEV_DEP)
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

else

PKG_BUILD_DIR:=$(BUILD_DIR)/$(PKG_NAME)-$(PKG_VERSION)

include $(INCLUDE_DIR)/package.mk

define Build/Prepare
	mkdir -p $(PKG_BUILD_DIR)
endef

define Build/Configure
endef

define Build/Compile
	python3 "$(dir $(realpath $(firstword $(MAKEFILE_LIST))))../scenarios/build_modular_packages.py" \
		--out-dir "$(PKG_BUILD_DIR)/out" \
		--work-dir "$(PKG_BUILD_DIR)" \
		--version "$(PKG_VERSION)" \
		--release "$(PKG_RELEASE)" \
		--stage-only
endef

define DDPackageBase
  SECTION:=luci
  CATEGORY:=LuCI
  SUBMENU:=3. Applications
  PKGARCH:=all
endef

define Package/doanduy-modem-common
  $(call DDPackageBase)
  TITLE:=DoanDuy Modem Shared AT/Bus Library (0 Daemon, 0 kmod)
  DEPENDS:=+flock +coreutils +coreutils-timeout +coreutils-stat +jsonfilter +ubus +atinout +usb-modeswitch +PACKAGE_luci-base:lua +PACKAGE_luci-base:luci-lib-nixio +PACKAGE_luci-base:coreutils-stty +USB_SUPPORT:kmod-usb-acm +USB_SUPPORT:kmod-usb-serial-option +USB_SUPPORT:kmod-usb-serial-wwan
endef

define Package/doanduy-modem-common/conffiles
/etc/config/doanduy_5g_stash
/etc/config/doanduy_at_pins.dat
/etc/config/.custom_at_port_owner
/etc/config/doanduy_pwr_obligations
/etc/config/doanduy_apn_cache.dat
endef

define Package/doanduy-modem-common/install
	$(INSTALL_DIR) $(1)
	$(CP) $(PKG_BUILD_DIR)/stage/doanduy-modem-common/. $(1)/
endef

define Package/doanduy-modem-common/postinst
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
for _df in /etc/uci-defaults/99-doanduy-*-common; do
	[ -f "$$_df" ] && /bin/sh "$$_df" >/dev/null 2>&1 && rm -f "$$_df"
done
rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache 2>/dev/null || true
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && /bin/sh /usr/lib/doanduy_pkg_hooks.sh enqueue_rpcd >/dev/null 2>&1 || true
exit 0
endef

define Package/doanduy-modem-common/prerm
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh prerm mod common "$$@"
exit 0
endef

define Package/luci-app-doanduy-mesh
  $(call DDPackageBase)
  TITLE:=DoanDuy Auto-Mesh Da Chip, NSS/HNAT/WED Optimizer & Dual-Channel OTA
  DEPENDS:=+luci-base +rpcd +rpcd-mod-iwinfo +ubus +jsonfilter +curl +ca-bundle +lua +lua-cjson +luci-lib-nixio +coreutils +coreutils-timeout +coreutils-stat +flock +iw +conntrack +usign +(!PACKAGE_iwinfo-ucode):iwinfo +(!PACKAGE_ip-full):ip-tiny +(!PACKAGE_nftables-nojson):nftables-json +PACKAGE_luci-base:ucode +PACKAGE_luci-base:ucode-mod-fs +PACKAGE_luci-base:ucode-mod-uci +PACKAGE_luci-base:coreutils-base64 +PACKAGE_luci-base:iputils-arping +PACKAGE_luci-base:ip-bridge +PACKAGE_firewall4:kmod-nft-bridge $(DD_EVDEV_DEP)
endef

define Package/luci-app-doanduy-mesh/conffiles
/etc/config/doanduy_access
/etc/config/doanduy_ota
/etc/config/doanduy_mesh
/etc/config/doanduy_mesh_peer_map
/etc/config/doanduy_mesh_orig_wifi.json
/etc/config/doanduy_mesh_orig_net.json
/etc/config/doanduy_mesh_orig_dhcp.json
/etc/config/doanduy_mesh_paused_aps
/etc/config/doanduy_mesh_ap_roam_snap
/etc/config/doanduy_mesh_saved_svc
/etc/config/doanduy_mesh_wired_wan
/etc/sysctl.d/99-zz-doanduy-opt.conf
endef

define Package/luci-app-doanduy-mesh/install
	$(INSTALL_DIR) $(1)
	$(CP) $(PKG_BUILD_DIR)/stage/luci-app-doanduy-mesh/. $(1)/
endef

define Package/luci-app-doanduy-mesh/postinst
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh postinst "$$@"
exit 0
endef

define Package/luci-app-doanduy-mesh/prerm
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh prerm "$$@"
exit 0
endef

define Package/luci-app-doanduy-dialer
  $(call DDPackageBase)
  TITLE:=DoanDuy 5G/LTE Auto-Dialer & 06:00-07:00 5G Recovery Watchdog
  DEPENDS:=+luci-app-doanduy-mesh +doanduy-modem-common +uqmi +umbim +comgt +wwan +usb-modeswitch +PACKAGE_luci-base:tc-tiny +PACKAGE_firewall4:kmod-sched-cake +USB_SUPPORT:kmod-usb-acm +USB_SUPPORT:kmod-usb-net-qmi-wwan +USB_SUPPORT:kmod-usb-net-cdc-mbim +USB_SUPPORT:kmod-usb-serial-option +USB_SUPPORT:kmod-usb-net-cdc-ncm +USB_SUPPORT:kmod-usb-net-rndis @!PACKAGE_qmodem @!PACKAGE_luci-app-qmodem @!PACKAGE_luci-app-qmodem-next @!PACKAGE_quectel-cm-5g @!PACKAGE_quectel_CM_5G_M @!PACKAGE_quectel-CM-5G-M
endef

define Package/luci-app-doanduy-dialer/install
	$(INSTALL_DIR) $(1)
	$(CP) $(PKG_BUILD_DIR)/stage/luci-app-doanduy-dialer/. $(1)/
endef

define Package/luci-app-doanduy-dialer/postinst
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
for _df in /etc/uci-defaults/99-doanduy-*-dialer; do
	[ -f "$$_df" ] && /bin/sh "$$_df" >/dev/null 2>&1 && rm -f "$$_df"
done
rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache 2>/dev/null || true
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && /bin/sh /usr/lib/doanduy_pkg_hooks.sh enqueue_rpcd >/dev/null 2>&1 || true
exit 0
endef

define Package/luci-app-doanduy-dialer/prerm
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh prerm mod dialer "$$@"
exit 0
endef

define Package/luci-app-doanduy-sms
  $(call DDPackageBase)
  TITLE:=DoanDuy SIM Manager, SMS USB/PCIe, USSD & Auto-Renew
  DEPENDS:=+luci-app-doanduy-mesh +doanduy-modem-common +sms-tool +atinout +PACKAGE_luci-base:coreutils-stty
endef

define Package/luci-app-doanduy-sms/conffiles
/etc/config/allowed_iccids.dat
/etc/config/default_sim_iccid
/etc/config/sms_custom_time.dat
/etc/config/sms_renew_package.dat
/etc/config/sms_renew_dest.dat
/etc/config/sms_schedule_state.dat
/etc/config/doanduy_sms_tx_ledger
/etc/config/doanduy_sms_tg_mirror
/etc/config/sms_roll_history.dat
/etc/config/sim_last_sent.dat
/etc/config/emergency_phone.dat
endef

define Package/luci-app-doanduy-sms/install
	$(INSTALL_DIR) $(1)
	$(CP) $(PKG_BUILD_DIR)/stage/luci-app-doanduy-sms/. $(1)/
endef

define Package/luci-app-doanduy-sms/postinst
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
for _df in /etc/uci-defaults/99-doanduy-*-sms; do
	[ -f "$$_df" ] && /bin/sh "$$_df" >/dev/null 2>&1 && rm -f "$$_df"
done
rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache 2>/dev/null || true
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && /bin/sh /usr/lib/doanduy_pkg_hooks.sh enqueue_rpcd >/dev/null 2>&1 || true
exit 0
endef

define Package/luci-app-doanduy-sms/prerm
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh prerm mod sms "$$@"
exit 0
endef

define Package/luci-app-doanduy-rf
  $(call DDPackageBase)
  TITLE:=DoanDuy 5G RF Band/Cell Lock, AT Terminal, IMEI & TTL
  DEPENDS:=+luci-app-doanduy-mesh +doanduy-modem-common +atinout +PACKAGE_luci-base:coreutils-stty
endef

define Package/luci-app-doanduy-rf/conffiles
/etc/config/original_imei.dat
/etc/custom_ttl.dat
endef

define Package/luci-app-doanduy-rf/install
	$(INSTALL_DIR) $(1)
	$(CP) $(PKG_BUILD_DIR)/stage/luci-app-doanduy-rf/. $(1)/
endef

define Package/luci-app-doanduy-rf/postinst
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
for _df in /etc/uci-defaults/99-doanduy-*-rf; do
	[ -f "$$_df" ] && /bin/sh "$$_df" >/dev/null 2>&1 && rm -f "$$_df"
done
rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache 2>/dev/null || true
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && /bin/sh /usr/lib/doanduy_pkg_hooks.sh enqueue_rpcd >/dev/null 2>&1 || true
exit 0
endef

define Package/luci-app-doanduy-rf/prerm
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh prerm mod rf "$$@"
exit 0
endef

define Package/luci-app-doanduy-mwan
  $(call DDPackageBase)
  TITLE:=DoanDuy Auto Multi-WAN Bonding (2-14 WAN) & PassWall Hub
  DEPENDS:=+luci-app-doanduy-mesh +PACKAGE_firewall4:kmod-gre +PACKAGE_luci-base:tc-tiny
endef

define Package/luci-app-doanduy-mwan/conffiles
/etc/config/doanduy_mwan
/etc/doanduy_mwan.slots
/etc/doanduy_mwan.usage
/etc/doanduy_mwan_banking_paths
endef

define Package/luci-app-doanduy-mwan/install
	$(INSTALL_DIR) $(1)
	$(CP) $(PKG_BUILD_DIR)/stage/luci-app-doanduy-mwan/. $(1)/
endef

define Package/luci-app-doanduy-mwan/postinst
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
for _df in /etc/uci-defaults/99-doanduy-*-mwan; do
	[ -f "$$_df" ] && /bin/sh "$$_df" >/dev/null 2>&1 && rm -f "$$_df"
done
rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache 2>/dev/null || true
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && /bin/sh /usr/lib/doanduy_pkg_hooks.sh enqueue_rpcd >/dev/null 2>&1 || true
exit 0
endef

define Package/luci-app-doanduy-mwan/prerm
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh prerm mod mwan "$$@"
exit 0
endef

define Package/luci-app-doanduy-adshield
  $(call DDPackageBase)
  TITLE:=DoanDuy AdShield DNS AdBlock & Clean DNS
  DEPENDS:=+luci-app-doanduy-mesh
endef

define Package/luci-app-doanduy-adshield/conffiles
/etc/config/adshield_status
/etc/config/adshield_family
/etc/config/adshield_custom.conf
/etc/config/clean_dns.conf
/etc/config/clean_dns.disabled
endef

define Package/luci-app-doanduy-adshield/install
	$(INSTALL_DIR) $(1)
	$(CP) $(PKG_BUILD_DIR)/stage/luci-app-doanduy-adshield/. $(1)/
endef

define Package/luci-app-doanduy-adshield/postinst
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
for _df in /etc/uci-defaults/99-doanduy-*-adshield; do
	[ -f "$$_df" ] && /bin/sh "$$_df" >/dev/null 2>&1 && rm -f "$$_df"
done
rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache 2>/dev/null || true
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && /bin/sh /usr/lib/doanduy_pkg_hooks.sh enqueue_rpcd >/dev/null 2>&1 || true
exit 0
endef

define Package/luci-app-doanduy-adshield/prerm
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh prerm mod adshield "$$@"
exit 0
endef

define Package/luci-app-doanduy-smarthome
  $(call DDPackageBase)
  TITLE:=DoanDuy SmartHome Hub (Auto-IP, IR S06, Tuya Local, ESP32 Voice)
  DEPENDS:=+luci-app-doanduy-mesh
endef

define Package/luci-app-doanduy-smarthome/conffiles
/etc/config/doanduy_smarthome.json
/etc/config/doanduy_smarthome_keys.json
/etc/duytv_s06_config.json
endef

define Package/luci-app-doanduy-smarthome/install
	$(INSTALL_DIR) $(1)
	$(CP) $(PKG_BUILD_DIR)/stage/luci-app-doanduy-smarthome/. $(1)/
endef

define Package/luci-app-doanduy-smarthome/postinst
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
for _df in /etc/uci-defaults/99-doanduy-*-smarthome; do
	[ -f "$$_df" ] && /bin/sh "$$_df" >/dev/null 2>&1 && rm -f "$$_df"
done
rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache 2>/dev/null || true
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && /bin/sh /usr/lib/doanduy_pkg_hooks.sh enqueue_rpcd >/dev/null 2>&1 || true
exit 0
endef

define Package/luci-app-doanduy-smarthome/prerm
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh prerm mod smarthome "$$@"
exit 0
endef

define Package/luci-app-doanduy-sentinel
  $(call DDPackageBase)
  TITLE:=DoanDuy AI Sentinel, Telegram Multi-Bot, Camera NVR & Remote Access
  DEPENDS:=+luci-app-doanduy-mesh
endef

define Package/luci-app-doanduy-sentinel/conffiles
/etc/config/camera
/etc/config/cctv_bot
/etc/config/sentinel_bots.json
/etc/config/sentinel_cameras.conf
/etc/config/doanduy_vault
/etc/config/doanduy_vault_multi.json
/etc/config/telegram_bot.conf
/etc/config/tailscale_authkey
/etc/config/tailscale_hostname
/etc/config/tailscale_disabled
/etc/config/tailscale_ip
/etc/config/tailscale_subnet
/etc/config/gemini_api.key
/etc/dropbear/duytv_tunnel_id
endef

define Package/luci-app-doanduy-sentinel/install
	$(INSTALL_DIR) $(1)
	$(CP) $(PKG_BUILD_DIR)/stage/luci-app-doanduy-sentinel/. $(1)/
endef

define Package/luci-app-doanduy-sentinel/postinst
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
for _df in /etc/uci-defaults/99-doanduy-*-sentinel; do
	[ -f "$$_df" ] && /bin/sh "$$_df" >/dev/null 2>&1 && rm -f "$$_df"
done
rm -f /tmp/luci-indexcache* 2>/dev/null || true
rm -rf /tmp/luci-modulecache 2>/dev/null || true
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && /bin/sh /usr/lib/doanduy_pkg_hooks.sh enqueue_rpcd >/dev/null 2>&1 || true
exit 0
endef

define Package/luci-app-doanduy-sentinel/prerm
#!/bin/sh
[ "$${IPKG_NO_SCRIPT:-0}" = "1" ] && exit 0
[ -n "$${IPKG_INSTROOT:-}" ] && exit 0
[ -n "$${APK_INSTALL_ROOT:-}" ] && exit 0
[ -r /usr/lib/doanduy_pkg_hooks.sh ] && exec /bin/sh /usr/lib/doanduy_pkg_hooks.sh prerm mod sentinel "$$@"
exit 0
endef

define Package/luci-app-doanduy-modem
  $(call DDPackageBase)
  TITLE:=DoanDuy Full Suite Meta-Package (All 9 Modular Packages)
  DEPENDS:=+doanduy-modem-common +luci-app-doanduy-mesh +luci-app-doanduy-dialer +luci-app-doanduy-sms +luci-app-doanduy-rf +luci-app-doanduy-mwan +luci-app-doanduy-adshield +luci-app-doanduy-smarthome +luci-app-doanduy-sentinel
endef

define Package/luci-app-doanduy-modem/install
	:
endef

$(eval $(call BuildPackage,doanduy-modem-common))
$(eval $(call BuildPackage,luci-app-doanduy-mesh))
$(eval $(call BuildPackage,luci-app-doanduy-dialer))
$(eval $(call BuildPackage,luci-app-doanduy-sms))
$(eval $(call BuildPackage,luci-app-doanduy-rf))
$(eval $(call BuildPackage,luci-app-doanduy-mwan))
$(eval $(call BuildPackage,luci-app-doanduy-adshield))
$(eval $(call BuildPackage,luci-app-doanduy-smarthome))
$(eval $(call BuildPackage,luci-app-doanduy-sentinel))
$(eval $(call BuildPackage,luci-app-doanduy-modem))

endif

# call BuildPackage - OpenWrt buildroot signature
