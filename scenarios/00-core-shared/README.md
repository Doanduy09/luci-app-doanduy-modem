# Nhóm 00: Thư Viện Lõi Dùng Chung, Hotplug, Nút Cứng, CGI Mesh & Kiểm Soát Truy Cập

Nhóm nền tảng bảo vệ **21 tệp lõi dùng chung** giữa các kịch bản `01..09`, đảm bảo **100% tệp trong `luci-app-doanduy-modem/root/` và `htdocs/`** đều được kiểm soát bởi `manifest.json` và `Golden Lock SHA256`.

## Danh sách 21 tệp thuộc Nhóm 00

| Tệp trong repo | Đích trên Router | Mode |
| :--- | :--- | :---: |
| `luci-app-doanduy-modem/root/etc/config/doanduy_access` | `/etc/config/doanduy_access` | `644` |
| `luci-app-doanduy-modem/root/etc/hotplug.d/dhcp/25-doanduy-access` | `/etc/hotplug.d/dhcp/25-doanduy-access` | `755` |
| `luci-app-doanduy-modem/root/etc/hotplug.d/iface/98-doanduy-wwan-rps` | `/etc/hotplug.d/iface/98-doanduy-wwan-rps` | `755` |
| `luci-app-doanduy-modem/root/etc/hotplug.d/iface/99-doanduy-tailscale` | `/etc/hotplug.d/iface/99-doanduy-tailscale` | `755` |
| `luci-app-doanduy-modem/root/etc/hotplug.d/neigh/25-doanduy-access` | `/etc/hotplug.d/neigh/25-doanduy-access` | `755` |
| `luci-app-doanduy-modem/root/etc/hotplug.d/ntp/25-doanduy-access` | `/etc/hotplug.d/ntp/25-doanduy-access` | `755` |
| `luci-app-doanduy-modem/root/etc/hotplug.d/tty/98-doanduy-modem-unpark` | `/etc/hotplug.d/tty/98-doanduy-modem-unpark` | `755` |
| `luci-app-doanduy-modem/root/etc/init.d/doanduy_access` | `/etc/init.d/doanduy_access` | `755` |
| `luci-app-doanduy-modem/root/etc/init.d/doanduy_ts_recover` | `/etc/init.d/doanduy_ts_recover` | `755` |
| `luci-app-doanduy-modem/root/etc/rc.button/BTN_0` | `/etc/rc.button/BTN_0` | `755` |
| `luci-app-doanduy-modem/root/etc/rc.button/BTN_9` | `/etc/rc.button/BTN_9` | `755` |
| `luci-app-doanduy-modem/root/usr/bin/doanduy_access` | `/usr/bin/doanduy_access` | `755` |
| `luci-app-doanduy-modem/root/usr/lib/doanduy_dialer_stash.sh` | `/usr/lib/doanduy_dialer_stash.sh` | `644` |
| `luci-app-doanduy-modem/root/usr/lib/doanduy_modem_common.sh` | `/usr/lib/doanduy_modem_common.sh` | `644` |
| `luci-app-doanduy-modem/root/usr/lib/doanduy_pkg_hooks.sh` | `/usr/lib/doanduy_pkg_hooks.sh` | `755` |
| `luci-app-doanduy-modem/root/usr/lib/doanduy_uci_tx.sh` | `/usr/lib/doanduy_uci_tx.sh` | `644` |
| `luci-app-doanduy-modem/root/usr/lib/lua/doanduy/mesh_udp_relay.lua` | `/usr/lib/lua/doanduy/mesh_udp_relay.lua` | `644` |
| `luci-app-doanduy-modem/root/usr/libexec/doanduy_evsw_watch.lua` | `/usr/libexec/doanduy_evsw_watch.lua` | `755` |
| `luci-app-doanduy-modem/root/usr/libexec/doanduy_mesh_button.sh` | `/usr/libexec/doanduy_mesh_button.sh` | `755` |
| `luci-app-doanduy-modem/root/www/cgi-bin/mesh_join` | `/www/cgi-bin/mesh_join` | `755` |
| `luci-app-doanduy-modem/root/www/cgi-bin/mesh_probe` | `/www/cgi-bin/mesh_probe` | `755` |

## Kiểm tra độc lập

- Trên Linux / CI:
  ```sh
  sh scenarios/run_scenario.sh check 00-core-shared
  sh scenarios/00-core-shared/check-core.sh
  ```
- Trên Windows:
  ```powershell
  .\scenarios\run_scenario.ps1 -Group 00-core-shared -Action check
  ```
