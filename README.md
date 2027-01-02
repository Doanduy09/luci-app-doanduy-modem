# LuCI App DoanDuy Modem & 5G Sentinel Suite

Ứng dụng quản trị chuyên sâu dành cho Modem 5G PCIe & USB (Sierra Wireless EM9190 / Snapdragon SDX55, Quectel RM500Q/RM520N, Fibocom L860-GL/FM350, MediaTek T-Series) + Auto-Mesh Đa Chip, Multi-WAN Gộp Băng Thông, AdShield/Optimizer & Nhà Thông Minh Đa Năng trên nền tảng **ImmortalWrt / OpenWrt** hỗ trợ đầy đủ **47 nhóm ROM** (`Qualcomm Wi-Fi 7 IPQ95xx/IPQ53xx, Qualcomm Full-NSS IPQ807x/IPQ60xx, IPQ50xx, IPQ40xx, MediaTek Filogic MT7981/MT7986/MT7987/MT7988, MT7622, Ramips MT7621, Airoha EN7523, Rockchip ARMv8, ZTE ZWRT ZX279133/ZX279132, x86_64`).

---

## Phiên bản mã nguồn 3.0.0-r9 (Kiến trúc Mô-Đun 9 Gói Mesh-First)

- **9 gói mô-đun `.ipk` + `.apk` (APKv3 rootless)** tách sạch WWAN khỏi Mesh: `luci-app-doanduy-mesh` (gói lõi giao diện + OTA + `card_shield_opt.js`), `doanduy-modem-common` (thư viện modem dùng chung, `0` init.d), `luci-app-doanduy-dialer`, `luci-app-doanduy-sms`, `luci-app-doanduy-rf`, `luci-app-doanduy-mwan`, `luci-app-doanduy-adshield`, `luci-app-doanduy-smarthome`, `luci-app-doanduy-sentinel` (kèm gói monolith & meta tương thích ngược).
- **r9**:
  - `device_opt.sh doctor`: đọc thêm `duydoan5g_signal_cache_json` / `duydoan5g_signal_cache_*` (kiểm UID `0`, `! -L`, không g/o-writable, `<= 16 KB` khi live) để báo đúng `wwan_rat` (`5G SA`/`5G NSA`/`4G LTE`/`3G`).
  - `doanduy_vm_tunnel`: kiểm `ss` fail-closed và giới hạn chặt `src 127.0.0.1:<port>` trước khi thu hồi `sshd` cũ.
- **r8**:
  - `device_opt.sh doctor`: tách trạng thái `locks_unknown` (exit `2` khi lỗi mở khóa / thiếu `flock`), giữ probe non-blocking O(1) và lọc `0-Leak`.
  - `doanduy_ota preflight_rom`: xuất tường minh JSON boolean `"preflight_only":true` & `"cache_age_sec"` + biến môi trường `DOANDUY_OTA_MMC_DEV` để kiểm thử offline đầy đủ (`ready:true`, `ota_locked`, `cross_stack`, `insufficient_tmp_or_ram`).
  - `doanduy_vm_tunnel`: hỗ trợ `doanduy.remote.vm_port` theo từng router, bỏ `pkill -f` diện rộng, chỉ thu hồi tiến trình `sshd` cũ trên `127.0.0.1:<port>` khi **0** phiên `ESTABLISHED`, dùng `respawn 3600 30 0` (tự phục hồi vô hạn với cooldown 30s).
  - CI `build-ipk.yml`: chạy trực tiếp `python3 scenarios/test_v3_modular.py` (8 bài kiểm tra gồm bloat budgets & PRERM isolation) và `node tests/test-control-load.mjs`.
- **r7**: thêm `device_opt.sh doctor`, `doanduy_profile_backup --dry-run` (`preview_b64`), `doanduy_ota preflight_rom` và `test_modular_bloat_budgets()` (`common < 260KB`, `mesh < 3.6MB`).
- **r6**: hỗ trợ giữ SMS & ATI trên build non-dialer (`doanduy` không chọn `dialer` hoặc chế độ `proto` dùng `modemmanager`/`mbim`).

### Các thay đổi trước đây (v2.9.0)

- **r215** gia cố toàn diện chuẩn Zero-Defect (`CI Supply-Chain, Packaging, Core Shared Manifests, ACL & Runtime Hardening`):
  - Ghim cứng `PKG_HASH` SHA-256 tarball cố định cho `atinout`, ghim SHA-256 `apk-tools-static` từ nhánh Alpine stable + đóng gói `.apk` rootless UID/GID `0:0` không dùng `sudo`, giữ trọn gói phụ thuộc runtime điều kiện (`ucode*`, `ip-bridge`, `tc-tiny`, `kmod-nft-bridge`, `kmod-gre`, `kmod-sched-cake`) cho gói `.ipk`/`.apk` rời, tách quyền RPCD ACL (`luci-app-doanduy-modem` & `luci-app-doanduy-modem-admin`) và phủ kín 100% 10 nhóm kịch bản `00..09` dưới cổng CI Golden Lock.
- **r201–r214** đại tu toàn diện chuẩn `100/100` (4-Agent Micro-Audit + 6 Router Thật) & tích hợp giao thức gốc **Intel XMM (`xmm_ncm`) cho Fibocom L860-GL (`XMM7560`) / L850-GL (`XMM7360`)**:
  - **Hỗ trợ gốc Fibocom L860-GL / L850-GL (4G LTE-A Cat.16 Intel XMM USB VID `8087:095a` / `2cb7:0007`/`0009`)**: nhận diện `cdc_ncm` MAC `00:00:11:12:13:14` + tách kênh điều khiển `/dev/ttyACM2` (`bInterfaceNumber=04`) khỏi kênh dữ liệu `/dev/ttyACM0` (`/USBCDC/0`), truy vấn `AT+CGPADDR` & `AT+XDNS?` trước `AT+CGDATA="M-RAW_IP"`, tắt `ARP` trên NCM raw-IP, đọc sóng `AT+RSRP?`/`AT+RSRQ?`/`AT+XMCI?` và khóa băng tần LTE qua `AT+XACT`.
  - **Triệt tiêu 100% bão `wifi reload` 18s trên MediaTek `mt_wifi` (`A4-01`)**: `_mesh_live_relay_ap_active()` không bao giờ coi lỗi `iw dev` (`nl80211 not found`) là active giả và luôn kiểm tra cờ `IFF_UP` trước khi gọi `iwinfo` (chấm dứt hoàn toàn `rt28xx_ap_ioctl cmd [8be2]`).
  - **Khóa rò rỉ IPv6 GUA/ULA trên L2 Leaf (`A4-04`), kẹp MSS `1360` cho cả untagged & `802.1Q` VLAN trên `dd_mesh_l2_guard` (`A4-03`), lưu bền vững `temp_master_active` vào UCI chống split-brain 2 IP `.1` (`A2-15`) & nạp cổng 5G `wwan0`/`usb0` vào `fw4 flowtable` (`A4-07`)**.
  - **Nâng cấp an ninh & vòng đời gói (`A3-01..08`, `A4-06`, `A2-26..35`)**: khóa theo khe USB/PCIe `modem_at_<slot>.lock`, thực thi chặt `allowed_iccids.dat`, chống replay `mkdir` nguyên tử cho `mesh_ota`, chặn lộ `exportProfile` ở quyền `read`, tự động khởi động lại sạch `doanduy_mwan` khi nâng cấp gói `.apk`/`.ipk` (xóa tiến trình `(deleted)`), giảm 3× RAM `dnsmasq` của `adshield`.
- **r187–r200** hoàn thiện tổng thể theo phán quyết Hội đồng Blue/Red/Hermes Pool:
  - Vá toàn diện `send_telegram` (xoay IPv4 trực tiếp `149.154.166.110`/`149.154.167.220` chống nhà mạng VN reset TCP, ghi cache chống trùng sau khi gửi thành công, trả mã thoát thật, ép `TZ=ICT-7` và miễn chặn giờ đêm cho cảnh báo `[OTA`/`QUÁ NHIỆT`, thêm chế độ `--doc` gửi tệp).
  - Vá toàn diện `doanduy_ota` (sửa cổng RAM/tmpfs `&&` → `||`, thêm kiểm tra `/overlay` trước khi cài App, dọn `/etc/config/wireless` kiểu `mtwifi` sau backup khi lên K6.18 `mac80211`, hỗ trợ `usign` Ed25519 ký số manifest, tự gửi bản sao lưu cấu hình DoanDuy ra Telegram trước khi `sysupgrade`, sửa suy luận Rockchip PassWall2 & kiểm tra JSON Leaf-First Mesh OTA).
  - Vá rò rỉ 24/7 trên 4 lệnh BusyBox `find` (`mesh_probe`, `mesh_ota`, `doanduy_uci_tx.sh`, `cloud_cam_recorder_daemon.sh`), hợp nhất `DD_MESH_DONOR_BYPASS` trong `doanduy_mwan`, thêm guard L2 trong `doanduy_passwall_sync.sh`, bổ sung `doanduy_ota` vào `doanduy_pkg_hooks.sh`, nhận diện `ipq40`/`qcom` & đồng bộ `packet_steering` trong `device_opt.sh`.
  - Mở khóa 6 tiện ích thực chiến **0 KB RAM nhàn rỗi**: giao diện LuCI cho `AdShield` + `Clean DNS` + `Device Optimizer`, cảnh báo Telegram `QUÁ NHIỆT` trong Watchdog, Sao lưu/Khôi phục riêng cấu hình DoanDuy an toàn đổi nhánh, chỉ số đội hình Mesh on-demand + Nháy đèn LED/Reboot node phụ, `CAKE Egress` riêng cho cổng 5G WWAN và `Wake-on-LAN` 12 dòng Lua.
- **r186–r141**: Vá toàn bộ 19 lỗi trình quay số 4G→5G (FM350/EM9190/RM520N/T7xx), watchdog teardown, multicast_querier Controller-only, PassWall2 Donor bypass và hệ thống OTA 2 kênh. Xem chi tiết lịch sử trong [Releases](https://github.com/Doanduy09/luci-app-doanduy-modem/releases).
  - Bảo vệ Mesh Node (`! has_local_modem_hw` ở chế độ `node` hoặc đã ghép cụm) khỏi bị [auto_mesh](luci-app-doanduy-modem/root/usr/bin/auto_mesh) ép lên `controller` (`192.168.1.1`) khi bật `doanduy_mwan` hoặc cắm WAN dây phụ, đồng thời bỏ bẫy giữ `controller` giả khi router không modem mất Internet trực tiếp (`has_internet=false`).
  - Lưu bền vững `mesh.pairing_history=paired` và `mesh.last_master_bssid` trên Node để tự động nhận lại đúng Router Chính cũ khi khởi động lại từ bất kỳ phía nào: Controller đã ghép (`paired`) chỉ đóng cửa sổ `mesh_join_ap` sau 10 phút nhưng luôn giữ sóng `DOANDUY_MESH` để Node khởi động lại tự vào lại ngay, còn Node giữ `mesh_uplink`/`mesh_sta` suốt `210s` khi Controller khởi động lại (không phá cấu hình thành `192.168.1.1` ở mốc `85s`).
  - Bổ sung khóa `pollSeq` + `lowPingPending` trong [tab_mwan.js](luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mwan.js) để khi người dùng bấm chọn thủ công WAN ưu tiên Ping thấp (`mesh_uplink` / `duydoan_5g` / `wan`), vòng poll nền 4s không ghi đè mất trạng thái trong lúc chờ `setConfig` hoàn tất.
- **r140** sửa minh bạch telemetry Offload / NSS ECM: bổ sung `nss_ecm`, `nss_drv`, `mtk_hnat`, `nss_flows`, `offload_mode`, `offload_reason` vào [doanduy.mwan](luci-app-doanduy-modem/root/usr/libexec/rpcd/doanduy.mwan) và [device_opt.sh](luci-app-doanduy-modem/root/usr/bin/device_opt.sh); cập nhật [tab_mwan.js](luci-app-doanduy-modem/htdocs/luci-static/resources/doanduy/tab_mwan.js) hiển thị đúng `🚀 NSS/ECM Bật` khi Đơn WAN đang tăng tốc qua NSS và hiển thị rõ lý do (`Multi-WAN + TTL` / `PassWall`) khi tạm dừng NSS trên router Multi-WAN/Custom-TTL.
- **r139** sửa tiếp các lỗi sâu sau kiểm tra hội đồng (Codex + Grok + Gemini Pool) và 3 router live: sửa lỗi `cronloglevel='9'` gây chết `crond` trên `192.168.2.1` và đưa sửa cron lên trước bước ghi crontab; bật `duydoan_5g` sạch khi chuyển dialer tường minh; thêm `"iface"` vào schema `list()` & UI `tab_sms.js`, bắt buộc trạng thái `SIM PIN`/`SIM PUK` tường minh + xác nhận `READY` dưới khóa trước khi xóa chốt PIN; mở rộng danh sách chặn `sendAT` (`EGMREXT`/`SIMEI`/`MODIMEI`/`!NVENCRYPTIMEI`/`+CPIN=`); hạ quyền cache RF xuống `0600` và bảo toàn trạng thái ECM khi rollback TTL; truyền preflight callback đúng tham số thứ 3 cho `doanduy_uci_tx_commit` trong Safe-Mode rollback, chặn ghi đè phiên Safe-Mode đang chờ, tránh đếm trùng delta khi ICCID mới xuất hiện và giữ cờ `.quota_exceeded` khi chỉ reset một phần (`daily`/`monthly`).
- **r138** sửa lỗi P1/P2 từ rà soát an toàn: kiểm tra và giữ snapshot Safe-Mode đổi IP LAN trước khi commit & hoàn tác có khóa/xác minh kết quả; bảo vệ WAN QMI/MBIM & APN tùy chỉnh đang chạy khi cài/nâng cấp (chỉ chuyển dialer khi cấu hình mới hoặc bật di chuyển); cô lập chốt SIM PIN/PUK theo từng modem; bổ sung đủ các method thiếu vào `acl.d`; chặn lệnh AT phá hủy trong Terminal; đặt lại chu kỳ quota trước khi cộng mẫu đầu kỳ; chuyển CI dọn release về sau khi phát hành thành công và giữ tối thiểu 3 bản gần nhất; bổ sung `LICENSE` GPL-3.0.
- **r114–r137** bổ sung nút bật/tắt nhanh Auto-Proxy Hub, tách 8 nhóm kịch bản Golden Lock SHA256 và sửa nhiều lỗi Multi-WAN/Mesh/Watchdog. Xem gói `.ipk` và `.apk` đã phát hành trong [Releases](https://github.com/Doanduy09/luci-app-doanduy-modem/releases).

### Bảng kiểm thử modem và phục hồi kết nối

| Router | Modem | Firmware router | Giao thức | Bản đã thử | Kết quả phục hồi / giữ kết nối |
| :--- | :--- | :--- | :--- | :--- | :--- |
| ASUS TUF-AX6000 | Quectel RM502Q-GL | Chưa ghi bản firmware | MBIM | r15, phần cứng thật | Watchdog và phần hiển thị đã chạy. Dialer r15 không lấy lại IP trong lần thử. Thiết bị thử nghiệm đã quay về dialer trước đó. |
| ASUS TUF-AX6000 | Quectel RM502Q-GL | Chưa ghi bản firmware | MBIM | r114, chờ thử trên phần cứng | Chưa có kết quả xác nhận lấy lại IP sau mất sóng trong repo. |
| Mô phỏng watchdog | — | — | IPv4/IPv6 dual-stack | r112, [test hồi quy](./scenarios/01-dialer-watchdog/check-watchdog.sh) | Với cả hai họ địa chỉ đã được cấp, ping IPv6 thất bại và ping IPv4 thành công, test yêu cầu watchdog báo IPv4 còn truy cập được (`reachable_ipv4_http_unverified`). |
| Router thử nghiệm dual-stack | Ghi model khi thử | Ghi bản firmware khi thử | Ghi QMI hoặc MBIM khi thử | r114, chờ thử trên phần cứng | Cần xác nhận IPv4 tiếp tục truyền dữ liệu và watchdog không reset modem do riêng phép dò IPv6 thất bại. |

### Xác nhận r114 trên router thử nghiệm

1. **RM502Q-GL qua MBIM.** Ghi model router, bản firmware router và modem, APN, giao diện WWAN và phiên bản gói. Khi đường MBIM đang hoạt động, tạo một đợt mất sóng có kiểm soát. Từ lúc sóng trở lại, đo thời gian đến khi WWAN có IP và truyền dữ liệu lại. Ghi IPv4 và IPv6 riêng theo cấu hình PDP, cùng hành động watchdog đã thực hiện nếu có.
2. **IPv6 lỗi, IPv4 vẫn chạy.** Trên một phiên dual-stack đã có cả hai họ địa chỉ, tạo lỗi ở đường dò IPv6 và giữ một luồng IPv4 đang chạy qua đúng giao diện WWAN. Xác nhận luồng IPv4 tiếp tục hoạt động trong thời gian lỗi và log watchdog không ghi nhận reset modem do phép dò IPv6 đó.
3. **Ghi kết quả.** Lưu trạng thái trước, trong và sau phép thử bằng `ifstatus <giao_diện_WWAN>` và `logread | grep -E 'duydoan5g|doanduy-watchdog'`. Ghi `đạt`, `không đạt` hoặc `chưa thử` cùng thời gian phục hồi nếu đo được. Che IP công cộng, ICCID và IMEI trước khi chia sẻ log.

## 🗂️ Cấu Trúc Tách Kịch Bản Độc Lập

Repo có **10 nhóm kịch bản (`00..09` — 9 nhóm chức năng + 1 nhóm Core Shared)** phủ kín 100% tệp mã nguồn. Xem [bản đồ module và kiểm thử](./SCENARIO_INDEX.md) để biết tệp và lệnh tương ứng từng nhóm.

| Nhóm | Thư mục kịch bản | Chức năng |
| :--- | :--- | :--- |
| **00** | [Core Shared](./scenarios/00-core-shared/README.md) | Thư viện lõi giao dịch UCI nguyên tử, hàm modem dùng chung, lifecycle hooks, hotplug, nút cứng & kiểm soát truy cập. |
| **01** | [Dialer và Watchdog](./scenarios/01-dialer-watchdog/README.md) | Quay số QMI, MBIM hoặc AT/DHCP cho modem USB và PCIe, giám sát và phục hồi kết nối. |
| **02** | [SIM và SMS](./scenarios/02-sim-sms/README.md) | Quản lý SIM, gửi/đọc SMS tiếng Việt và hẹn giờ gia hạn. |
| **03** | [RF, băng tần và IMEI](./scenarios/03-rf-band-imei/README.md) | Theo dõi sóng LTE/5G NR, khóa băng tần hoặc trạm, TTL và lệnh AT. |
| **04** | [Sentinel, Telegram và truy cập từ xa](./scenarios/04-sentinel-telegram-remote/README.md) | Telegram, camera, AI Sentinel, kho khóa và Tailscale. |
| **05** | [AdShield và tối ưu hệ thống](./scenarios/05-adshield-optimizer/README.md) | DNS, chặn quảng cáo, tối ưu phần cứng và log. |
| **06** | [Nhà thông minh](./scenarios/06-smarthome/README.md) | Phát hiện thiết bị trong LAN, quản lý điều khiển và hành động. |
| **07** | [Auto-Mesh](./scenarios/07-auto-mesh/README.md) | Ghép node đa chipset, cấu hình vai trò và đường uplink. |
| **08** | [Multi-WAN](./scenarios/08-multiwan/README.md) | Cân bằng tải theo luồng, chuyển tuyến khi WAN lỗi, kiểm tra Ping/DNS, giới hạn dung lượng theo WAN và tích hợp PassWall. |
| **09** | [OTA & Sao Lưu](./scenarios/09-ota/README.md) | Kiểm tra OTA 2 kênh (App & ROM), xác thực chữ ký `usign` Ed25519, khóa an toàn RAM/tmpfs/overlay, nâng cụm Mesh Leaf-First & sao lưu riêng cấu hình DoanDuy. |

### Kiểm tra theo nhóm

Trên Windows, chạy từ thư mục gốc của repo:

```powershell
.\scenarios\run_scenario.ps1 -Action list
.\scenarios\run_scenario.ps1 -Group 01-dialer-watchdog -Action check
.\scenarios\run_scenario.ps1 -Group 08-multiwan -Action check
```

Có thể dùng `-Group all` để kiểm tra nhanh cả 10 nhóm (`00..09`). Trên Linux hoặc CI, chạy kiểm thử hành vi với BusyBox `ash`:

```sh
busybox ash scenarios/01-dialer-watchdog/check-mbim.sh
busybox ash scenarios/01-dialer-watchdog/check-watchdog.sh
busybox ash scenarios/01-dialer-watchdog/check-ip-loss.sh
busybox ash scenarios/08-multiwan/check-multiwan.sh
```

Để nạp riêng một nhóm lên router thử nghiệm, dùng tên thư mục đầy đủ và địa chỉ thực tế của router:

```powershell
.\scenarios\run_scenario.ps1 -Group 06-smarthome -Action deploy -Router 192.168.1.1
```

---

## 🌟 Tính Năng & Kịch Bản Phân Rã (Modular Scenarios)

### 📬 Kịch Bản 1: Quản Lý SIM & Hộp Thư SMS PCIe Thông Minh
* Hỗ trợ đọc và gửi SMS qua cổng AT `/dev/wwan0at0` hoặc QMI WMS `/dev/wwan0qmi0`.
* Giải mã chuẩn xác **tiếng Việt Unicode UCS2 / UTF-8** không lỗi font.
* Hiển thị danh thiếp tin nhắn trực quan, nút **📋 Sao Chép (Copy 1-click)** mã OTP / cước data và xóa tin nhắn an toàn.
* Tự động quét 2 vùng nhớ SIM (`SM`) và Modem (`ME`).

### 📶 Kịch Bản 2: Quản Trị Sóng 5G, Khóa Băng Tần (Band Locking) & Lệnh AT
* Khóa băng tần linh hoạt: LTE B1/B3/B7/B8/B20/B28 & 5G NR N1/N3/N28/N41/N77/N78.
* Khóa trạm phát sóng di động (PCI / Cell Lock) cố định trạm sóng khỏe nhất.
* Chỉnh sửa **TTL (Time to Live)** chống bóp băng thông khi phát hotspot.
* Thiết bị đầu cuối lệnh AT (AT Terminal) tương tác trực tiếp với modem.

### Watchdog phục hồi khi mất IP WAN

- Watchdog theo dõi giao diện WWAN đã chọn. Khi cấu hình dual-stack, phép dò IPv6 thất bại trong lúc IPv4 còn hoạt động không kích hoạt reset modem. Nếu giao diện từng có IP rồi mất cả IPv4 lẫn IPv6, watchdog xác nhận khoảng 30 giây. Khi netifd đang kết nối lại, nó chờ tối đa 180 giây từ lúc phát hiện mất IP.
- Sau khi nhận diện đúng thiết bị, watchdog thử khởi động lại modem Quectel USB được hỗ trợ hoặc dùng cơ chế reset USB/PCIe mà driver cung cấp. Mỗi đợt thử một lần và cách đợt thử trước ít nhất 15 phút.
- Reset giúp thiết lập lại phiên dữ liệu. Số liệu theo dõi trên router gồm trạng thái kết nối và bộ đếm mạng. RAM nội bộ modem chưa có số đo từ cơ chế này.

### 🤖 Kịch Bản 4: Quản Lý Không Giới Hạn Camera IP & Đa Bot Telegram
* Quản lý động danh sách Camera IP RTSP không giới hạn số lượng.
* Quản lý đa Bot Telegram: Từng Bot chuyên trách cho từng Camera, Bot báo trộm, Bot báo cháy khói, Kênh/Nhóm gia đình.
* Nút **⚡ Test Bot** kiểm tra trực tiếp kết nối Telegram API ngay trên trình duyệt.

### 🔐 Kịch Bản 5: Két Sắt Bảo Mật Tuyệt Đối (Zero-Leak Vault)
* Lưu trữ an toàn Gemini AI Key, Tailscale Auth Key, Telegram Token với quyền `chmod 600`.
* **Bảo Mật Hệ Thống Cấp Doanh Nghiệp:** Tự động bảo vệ các tham số thiết bị và mã định danh phần cứng (Cryptographic Hash Verification), ngăn ngừa truy cập trái phép từ bên ngoài.

---

## 📦 Hướng Dẫn Cài Đặt (Installation)

### Cách 1: Thêm vào Feeds trong Firmware OpenWrt (Khuyên dùng)
Thêm dòng sau vào file `feeds.conf.default` trong mã nguồn build OpenWrt của bạn:
```text
src-git doanduy https://github.com/Doanduy09/luci-app-doanduy-modem.git
```
Sau đó cập nhật và cài đặt feed:
```bash
./scripts/feeds update -a
./scripts/feeds install -a -p doanduy
make menuconfig
# Chọn: LuCI -> 3. Applications -> <*> luci-app-doanduy-modem
make defconfig
grep '^CONFIG_PACKAGE_luci-app-doanduy-modem=y$' .config
```
Repo modem là một feed cho OpenWrt, ImmortalWrt và các fork dùng chung hệ thống build. Giữ các feed `luci` và `packages` của đúng nhánh firmware đã chọn. Feed này cung cấp thêm recipe `atinout`. Trình quay số DoanDuy quản lý phiên QMI, MBIM hoặc AT/DHCP bằng công cụ của OpenWrt. Chọn duy nhất trình quay số DoanDuy cho modem. Nếu router đang dùng QModem, gỡ trình quay số và dịch vụ QModem trước khi chuyển sang trình quay số DoanDuy.

- **Build lặp lại theo commit.** Thêm hậu tố `^<commit-đã-kiểm-thử>` vào URL của dòng `src-git` để ghim phiên bản feed.
- **Chọn card WWAN.** Để trống mục Thiết bị Modem để tự dò. Khi dùng nhiều card, có thể chọn cổng điều khiển hoặc khe vật lý như `usb:1-2` hay `pci:0000:01:00.0`. Các mã này lấy từ `/sys/bus/usb/devices` và `/sys/bus/pci/devices`. Khi card đã chọn bị rút, trình quay số đợi đúng card.
- **Driver theo thiết bị.** Kiểm tra `/dev/cdc-wdm*`, `/dev/wwan*` hoặc cổng AT tương ứng trên router. Modem PCIe cần driver MHI/WWAN phù hợp với SoC và kernel; bật `input-support` nếu nhánh đích dùng tùy chọn đó và cần nút mesh qua evdev.
- **ImageBuilder.** Dùng gói đã biên dịch và kho gói khớp bản firmware cùng kiến trúc. Chuẩn bị các gói native như `atinout` trong kho gói của ImageBuilder nếu firmware cần chúng.
- **Cài trên ROM khác.** Gói có script khởi tạo Watchdog, Auto-Mesh, Auto-Renew và AdShield. Đọc `99-luci-app-doanduy-modem` trước khi nhúng vào ROM có trình quản lý modem, DNS, nút cứng hoặc mesh riêng. Kiểm thử trên một thiết bị thử nghiệm trước khi triển khai.
- **Telegram và Tailscale.** Đồng bộ giờ hệ thống và cài `ca-bundle` để xác minh HTTPS. Tailscale tự cài từ kho gói đã cấu hình trên router. Với router thiếu dung lượng, có thể chọn sẵn `tailscale` khi tạo ROM nếu ảnh firmware còn đủ chỗ.

### Cách 2: Cài trực tiếp trên Router đang chạy (Hỗ trợ song song `.ipk` và `.apk`)
Tải gói tương ứng từ mục [Releases](https://github.com/Doanduy09/luci-app-doanduy-modem/releases):

**1. OpenWrt / ImmortalWrt <= 24.10 (chuẩn `opkg` `.ipk`):**
```bash
opkg update
opkg install luci-app-doanduy-modem_*.ipk
/etc/init.d/rpcd restart
/etc/init.d/uhttpd restart
```

**2. OpenWrt / ImmortalWrt 25.12 / 26+ (chuẩn `apk` `.apk` mới):**
```bash
apk add --no-network --allow-untrusted luci-app-doanduy-modem-*.apk || apk add --allow-untrusted luci-app-doanduy-modem-*.apk
/etc/init.d/rpcd restart
/etc/init.d/uhttpd restart
```

---

## 📜 Bản Quyền & Tác Giả
* **Tác giả:** DOANDUY (doanduy09@gmail.com)
* **Giấy phép:** GNU General Public License v3.0 (GPL-3.0)
