# Nhóm 09: Cập Nhật OTA Kép (App IPK/APK + ROM Sysupgrade + Mesh Leaf-First)

Kiểm thử hộp đen offline (dưới BusyBox ash) cho `/usr/bin/doanduy_ota`:
- Đọc tem `/rom/etc/doanduy_ota` (bất biến qua *Keep settings*) và đối chiếu board `/tmp/sysinfo/board_name`.
- Phát hiện App mới & ROM mới từ manifest tĩnh, từ chối khi sai SHA-256 hoặc RAM/board không khớp.
