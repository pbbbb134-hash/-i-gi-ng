# VoiceChanger.dylib — Fake Giọng Nữ Đa Dạng Cho iOS (Không Key, Không Jailbreak)

Tweak `.dylib` độc lập cho phép đổi giọng micro thời gian thực sang nhiều kiểu giọng nữ khi inject vào file `.ipa` (chạy được song song với các mod menu khác vì dùng UIKit thuần, không hook Metal/OpenGL).

## Tính năng
- **Không cần key, không cần jailbreak, không cần CydiaSubstrate** (nhúng sẵn `fishhook`).
- **6 kiểu giọng nữ dựng sẵn:**
  1. **Nữ dịu dàng** — tự nhiên, nhẹ nhàng (`+4.5 st`)
  2. **Nữ ngọt ngào** — trong trẻo, mềm mại (`+6.0 st`)
  3. **Loli / Bé gái** — cao, nhí nhảnh (`+8.5 st`)
  4. **Chị gái** — trầm ấm, trưởng thành (`+3.2 st`)
  5. **Anime / Streamer** — sáng, sắc nét (`+7.2 st`)
  6. **Nữ dễ thương** — thanh thoát (`+6.8 st`)
- **3 thanh trượt tinh chỉnh riêng:** Cao độ (Pitch), Độ trong/Sáng, Lọc giọng trầm (Low-cut) để khớp với giọng thật của bạn.
- **Nút nổi 🎤** kéo thả tự do, tự bám mép màn hình; có thể ẩn đi và **chạm 3 ngón tay** để hiện lại.
- Chỉ xử lý **bus micro đầu vào** (không làm biến dạng tiếng game hay tiếng đồng đội).

---

## Cách tạo file `VoiceChanger.dylib` miễn phí (không cần máy Mac)

1. Tạo một tài khoản GitHub (nếu chưa có) và tạo 1 repository mới (Private hoặc Public đều được).
2. Tải toàn bộ thư mục này lên repository đó (giữ nguyên thư mục `.github/workflows/build.yml`, `Makefile` và `src/`).
3. Vào tab **Actions** trên GitHub → chọn workflow **Build VoiceChanger.dylib (iOS ARM64)** → đợi khoảng 1 phút cho đến khi hiện dấu tích xanh.
4. Bấm vào lần chạy vừa xong → kéo xuống mục **Artifacts** → tải về **`VoiceChanger-dylib`** → giải nén sẽ được file `VoiceChanger.dylib`.

*(Nếu bạn có máy Mac đã cài Xcode, chỉ cần mở Terminal trong thư mục này và gõ `make` là ra ngay `build/VoiceChanger.dylib`.)*

---

## Cách gắn (Inject) vào IPA 2

### Cách 1: Dùng Sideloadly (Windows / macOS)
1. Kéo **IPA 2** vào Sideloadly.
2. Mở **Advanced Options** → tích chọn **Inject dylibs/frameworks**.
3. Nhấn `+dylib/deb/bundle` → chọn file `VoiceChanger.dylib`.
4. Chọn **Export IPA** (hoặc nhấn **Start** để cài trực tiếp lên iPhone).

### Cách 2: Dùng ESign / Feather / KSign (trực tiếp trên iPhone)
1. Import `VoiceChanger.dylib` và **IPA 2** vào app ký.
2. Vào mục **Ký (Signature)** của IPA 2 → **Add Library (Thêm thư viện)** → chọn `VoiceChanger.dylib` → ký và cài đặt.

## Lưu ý khi sử dụng
- Đảm bảo app đã được cấp quyền **Micro** trong Cài đặt iPhone.
- Khi vào game/app, bật mic trong game rồi bấm nút nổi **🎤** ở cạnh màn hình để chọn giọng nữ.
- Nếu muốn giọng tự nhiên nhất, hãy nói thử rồi tinh chỉnh nhẹ thanh **Cao độ (Pitch)** từ `+4.0` đến `+7.0 st` sao cho hợp với tông giọng thật của bạn.
