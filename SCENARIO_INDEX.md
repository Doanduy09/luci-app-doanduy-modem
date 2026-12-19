# 🗂️ Bản Đồ Phân Tách 10 Nhóm Kịch Bản `00..09` (DOANDUY Modular Architecture — v2.9.0-r215)

Toàn bộ kho mã `luci-app-doanduy-modem` (hỗ trợ 26 nhóm ROM: `Qualcomm Wi-Fi 7 IPQ95xx/IPQ53xx, Qualcomm Full-NSS IPQ807x/IPQ60xx, IPQ50xx, IPQ40xx, MediaTek Filogic MT7981/MT7986/MT7988, MT7622, Ramips MT7621, Rockchip ARMv8, x86_64`) được chia thành **10 nhóm kịch bản (`00..09` — 9 nhóm chức năng + 1 nhóm Core Shared)** để quản lý, kiểm tra lỗi và nâng cấp từng phần — **kịch bản nào cần nâng cấp thì chỉ sửa đúng nhóm đó, tuyệt đối không chạm vào các nhóm đang chạy ổn định (`[VERIFIED-GOLDEN]`)**.

## Danh Mục 10 Nhóm Kịch Bản (`00..09`)

| Thư mục nhóm kịch bản | Chức năng đảm nhiệm | Quy mô | Kiểm tra hành vi (CI / Linux ash) | Kiểm tra nhanh (Windows PC) |
| :--- | :--- | :---: | :--- | :--- |
| [`scenarios/00-core-shared`](./scenarios/00-core-shared/README.md) | **Thư Viện Lõi Dùng Chung (UCI TX, Modem Common, Hooks), Hotplug, Nút Cứng, CGI Mesh & Kiểm Soát Truy Cập** | 21 tệp | `check-core.sh` | `./scenarios/run_scenario.ps1 -Group 00-core-shared -Action check` |
| [`scenarios/01-dialer-watchdog`](./scenarios/01-dialer-watchdog/README.md) | **Trình Quay Số 5G Thông Minh (USB & PCIe) & Watchdog Tự Phục Hồi** | 7 tệp | `check-wwan.sh`, `check-mbim.sh`, `check-watchdog.sh`, `check-dialer.sh`, `check-ip-loss.sh` | `./scenarios/01-dialer-watchdog/check.ps1` |
| [`scenarios/02-sim-sms`](./scenarios/02-sim-sms/README.md) | **Quản Lý SIM, Lịch Gia Hạn Tự Động & Hộp Thư SMS (USB & PCIe)** | 6 tệp | `check-sim-schedule.sh`, `check-sms.sh` | `./scenarios/02-sim-sms/check.ps1` |
| [`scenarios/03-rf-band-imei`](./scenarios/03-rf-band-imei/README.md) | **Modem 5G, Khóa Băng Tần, Khóa Trạm BTS, IMEI Luhn & TTL** | 7 tệp | `check-band-policy.sh`, `check-carrier-status.sh` | `./scenarios/03-rf-band-imei/check.ps1` |
| [`scenarios/04-sentinel-telegram-remote`](./scenarios/04-sentinel-telegram-remote/README.md) | **Telegram Đa Bot, AI Sentinel, NVR Camera, Kho Key Đa Tài Khoản & Kết Nối Từ Xa** | 11 tệp | `check-camera-sentinel.sh` | `./scenarios/04-sentinel-telegram-remote/check.ps1` |
| [`scenarios/05-adshield-optimizer`](./scenarios/05-adshield-optimizer/README.md) | **Chặn Quảng Cáo AdShield, Clean DNS, Tối Ưu Phần Cứng, Đọc Log & Khung Hệ Thống** | 12 tệp | `check-adshield-optimizer.sh` | `./scenarios/05-adshield-optimizer/check.ps1` |
| [`scenarios/06-smarthome`](./scenarios/06-smarthome/README.md) | **Nhà Thông Minh Tự Nhận Diện IP, Thiết Bị Vô Hạn, S06 IR & Voice ESP32** | 10 tệp | `check-smarthome.sh` | `./scenarios/06-smarthome/check.ps1` |
| [`scenarios/07-auto-mesh`](./scenarios/07-auto-mesh/README.md) | **Auto-Mesh Đa Chip Tự Động (Chính 192.168.1.1 <-> Phụ 192.168.1.10)** | 5 tệp | `check-mesh.sh` | `./scenarios/run_scenario.ps1 -Group 07-auto-mesh -Action check` |
| [`scenarios/08-multiwan`](./scenarios/08-multiwan/README.md) | **Multi-WAN Gộp Băng Thông Tự Động & Auto-Shift Tránh Trùng IP LAN** | 11 tệp | `check-multiwan.sh` | `./scenarios/run_scenario.ps1 -Group 08-multiwan -Action check` |
| [`scenarios/09-ota`](./scenarios/09-ota/README.md) | **Cập Nhật OTA Kép (App + ROM + Leaf-First Mesh + Ký Số Ed25519 & Sao Lưu Di Động)** | 10 tệp | `check-ota.sh` | `./scenarios/run_scenario.ps1 -Group 09-ota -Action check` |

---

## Cấu Trúc Module Hóa Đã Tách Nhỏ Bên Trong Gói

1. **Backend Nhà Thông Minh (`scenarios/06-smarthome`)** — tách thành **6 tệp chuyên biệt**:
   - `root/usr/libexec/rpcd/doanduy.smarthome`: Bộ điều phối RPCD mỏng gọn.
   - `root/usr/lib/lua/doanduy/smarthome/net_json.lua`: JSON 3 tầng + HTTP/TCP/UDP thuần `nixio` + Chống SSRF.
   - `root/usr/lib/lua/doanduy/smarthome/store.lua`: Kho khóa `chmod 600` + Quản lý thiết bị & bộ điều khiển v2.
   - `root/usr/lib/lua/doanduy/smarthome/catalog.lua`: 11 hãng Máy lạnh tự động + Kho IRDB Online 3.200+ thiết bị.
   - `root/usr/lib/lua/doanduy/smarthome/discovery.lua`: Tự nhận diện khi dán IP (`probeIp`) & Quét nhanh cả mạng LAN (`scanLanSmartDevices`).
   - `root/usr/lib/lua/doanduy/smarthome/drivers.lua`: 12 trình điều khiển thiết bị + Nút hành động tùy biến không giới hạn.

2. **Giao Diện LuCI (`htdocs/luci-static/resources/`)** — tách theo từng Tab độc lập:
   - `view/modem/control.js`: Khung điều hướng trung tâm mỏng gọn.
   - `doanduy/tab_sms.js`: Riêng cho **Nhóm 02 (Quản lý SIM & SMS)**.
   - `doanduy/tab_modem.js`: Riêng cho **Nhóm 03 (Modem 5G, Băng tần & Lệnh AT)**.
   - `doanduy/tab_sentinel.js`: Riêng cho **Nhóm 04 (Telegram, AI Sentinel, NVR & Từ xa)**.
   - `doanduy/smarthome.js` & `doanduy/smarthome_modal.js`: Riêng cho **Nhóm 06 (Nhà thông minh)**.
   - `doanduy/tab_mesh.js`: Riêng cho **Nhóm 07 (Auto-Mesh Đa Chip)**.
   - `doanduy/tab_mwan.js` & `doanduy/pw_hub.js`: Riêng cho **Nhóm 08 (Multi-WAN Gộp Băng Thông & PassWall Auto-Proxy Hub)**.
   - `doanduy/tab_ota.js`: Riêng cho **Nhóm 09 (Cập nhật OTA Kép App/ROM/Mesh & Sao lưu cấu hình)**.

---

## Cách Chạy Trên Máy Tính Anh Duy & Trên GitHub

```powershell
# 1. Xem danh sách toàn bộ 10 nhóm kịch bản (00..09) trên máy tính:
.\scenarios\run_scenario.ps1 -Action list

# 2. Kiểm tra riêng 1 nhóm (VD: chỉ kiểm tra nhóm Nhà Thông Minh):
.\scenarios\run_scenario.ps1 -Group 06-smarthome -Action check

# 3. Đẩy nóng riêng 1 nhóm lên Router 192.168.1.1 (9 nhóm còn lại giữ nguyên 100%):
.\scenarios\run_scenario.ps1 -Group 06-smarthome -Action deploy -Router 192.168.1.1
```
