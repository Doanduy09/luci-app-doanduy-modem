include $(TOPDIR)/rules.mk

PKG_NAME:=quectel-cm-5g
PKG_VERSION:=1.6.8
PKG_RELEASE:=1
PKG_LICENSE:=GPL-2.0

PKG_SOURCE_PROTO:=git
PKG_SOURCE_URL:=https://github.com/FUjr/QModem.git
PKG_SOURCE_VERSION:=cf4185da37e4b4c55d91508b359baaccb0ed8a86
PKG_MIRROR_HASH:=skip

include $(INCLUDE_DIR)/package.mk

define Package/quectel-cm-5g
  SECTION:=net
  CATEGORY:=Network
  SUBMENU:=WWAN
  TITLE:=High-speed QMI/MBIM 5G Connection Manager (quectel-cm & quectel-CM-M)
  DEPENDS:=+libjson-c +libpthread
endef

define Build/Prepare
	$(call Build/Prepare/Default)
	sed -i 's/-Werror //g; s/-Werror$$//g' $(PKG_BUILD_DIR)/application/quectel_CM_5G_M/src/Makefile
endef

define Build/Compile
	$(MAKE) -C $(PKG_BUILD_DIR)/application/quectel_CM_5G_M/src \
		$(TARGET_CONFIGURE_OPTS) \
		CC="$(TARGET_CC)" \
		CFLAGS="$(TARGET_CFLAGS) -Wno-error"
endef

define Package/quectel-cm-5g/install
	$(INSTALL_DIR) $(1)/usr/bin $(1)/usr/share/qmodem
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/application/quectel_CM_5G_M/src/quectel-CM $(1)/usr/bin/quectel-cm
	ln -sf quectel-cm $(1)/usr/bin/quectel-CM-M
	[ -f $(PKG_BUILD_DIR)/application/quectel_CM_5G_M/src/quectel-qmi-proxy ] && $(INSTALL_BIN) $(PKG_BUILD_DIR)/application/quectel_CM_5G_M/src/quectel-qmi-proxy $(1)/usr/bin/quectel-qmi-proxy || true
	[ -f $(PKG_BUILD_DIR)/application/quectel_CM_5G_M/src/quectel-mbim-proxy ] && $(INSTALL_BIN) $(PKG_BUILD_DIR)/application/quectel_CM_5G_M/src/quectel-mbim-proxy $(1)/usr/bin/quectel-mbim-proxy || true
	[ -f $(PKG_BUILD_DIR)/application/quectel_CM_5G_M/files/apns.json ] && $(INSTALL_DATA) $(PKG_BUILD_DIR)/application/quectel_CM_5G_M/files/apns.json $(1)/usr/share/qmodem/apns.json || true
endef

$(eval $(call BuildPackage,quectel-cm-5g))
