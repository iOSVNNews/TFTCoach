# TFT Coach (iOS)

App iPhone giúp chơi Đấu Trường Chân Lý (TFT): chạy model AI **TFT-Qwen3-0.6B** ngay trên máy (không cần mạng), báo **giữ vàng / lên cấp / roll** theo ván, và gợi ý **đội hình meta tự cập nhật** từ [lolchess.gg](https://lolchess.gg/meta) và [MetaTFT](https://www.metatft.com/comps), có ảnh tướng và trang bị.

> Dự án không chính thức, không liên quan Riot Games. Model gốc: [github.com/34306/LLM_TFT](https://github.com/34306/LLM_TFT) (Apache-2.0).

---

## 1. Tải và cài đặt

1. Vào trang **[Releases](https://github.com/iOSVNNews/TFTCoach/releases/latest)**, tải **`TFTCoach-Lite.ipa`**.
2. Cài file IPA bằng công cụ bạn hay dùng: **TrollStore**, **Sideloadly**, **ESign**...
3. Mở app. Lần đầu bấm **“Tải model (610 MB)”**. Chỉ tải một lần, giữ app mở, không khoá màn hình.
   - Cách khác: chép file `tft-qwen3-0.6b-q8_0.gguf` vào app **Tệp › Trên iPhone › TFT Coach**, rồi mở lại app.
4. Cần **iOS 15 trở lên**. Máy có GPU Metal sẽ chạy nhanh; máy cũ tự chuyển sang CPU (chậm hơn).

File **`TFTCoachTweak.dylib`** trong Release chỉ dành cho máy jailbreak / TrollStore muốn gắn HUD vào thẳng game. Người dùng bình thường **không cần**.

---

## 2. Màn hình chính

| Phần | Công dụng |
|---|---|
| **A− / A+** (góc phải trên) | Thu nhỏ / phóng to chữ toàn app. |
| **Thẻ HUD** (khung tối) | Rank, LP, dự đoán top 4, nhịp lobby, quyết định của AI. |
| **Khung kinh tế** (xanh/cam) | Lời khuyên giữ vàng / lên cấp / roll theo đội đang theo. |
| **HUD nổi** | Bật khung nổi (Hình trong hình) để xem khi đang chơi game. |
| **Báo: Bật/Tắt** | Rung + thông báo khi đến lúc roll hoặc shop có tướng cần. |
| **Thắng / Thua / Ghi trận** | Ghi kết quả để model dự đoán tự học theo cách bạn chơi. |
| **Đội hình đang theo** | Ảnh tướng, số sao, trang bị, tên đồ, lõi gợi ý. Chạm để đổi đội. |
| **Đổi đội hình / Cập nhật meta** | Mở danh sách đội meta, hoặc tải meta mới ngay. |

---

## 3. Đội hình meta tự cập nhật

- App tự tải đội hình mới nhất từ **lolchess.gg** (đội hình đề xuất) và **MetaTFT** (hạng trung bình, tỉ lệ top 4, top 1 từ hàng triệu trận Bạch Kim+).
- Tự cập nhật **khi mở app**, khi quay lại app, và **mỗi 3 giờ**. Muốn lấy ngay thì bấm **“Cập nhật meta”**, hoặc kéo danh sách đội xuống.
- Dòng chữ dưới nút cho biết lần cập nhật gần nhất và bản patch (ví dụ `lolchess v19.1c (SET 19) · MetaTFT 19.1c`).
- Dữ liệu được lưu lại trong máy, nên **không có mạng vẫn xem được** đội đã tải lần trước.
- Đội bạn đang theo cũng tự cập nhật tướng và đồ khi meta thay đổi.

**Chọn đội:** bấm **Đổi đội hình** → lọc **Tất cả / lolchess.gg / MetaTFT** → gõ tên đội hoặc tên tướng để tìm (ví dụ `Jinx`) → chạm vào đội muốn chơi.

Mỗi đội hiển thị:
- **Tier** (S/A/B/C), tên đội, nguồn, cách lên cấp (*Fast 8*, *Fast 9*, *Reroll L5/L6/L7*).
- **Ảnh tướng**: viền màu theo giá (xám 1 vàng, xanh lá 2, xanh dương 3, tím 4, vàng 5), **sao** ở trên, **3 ô trang bị** bên dưới.
- **Tên trang bị** cho từng tướng chủ lực và **lõi gợi ý** (với đội lolchess).

Bộ tư vấn kinh tế và AI sẽ **dùng đúng đội bạn chọn**: tướng trong shop trùng với đội sẽ được báo `🎯 Shop có ...`, kiểu roll (Fast 8 hay Reroll) quyết định lúc nào giữ vàng, lúc nào roll.

---

## 4. HUD nổi (Hình trong hình)

1. Trong app bấm **HUD nổi**. Một khung nhỏ hiện lên góc màn hình.
2. Vuốt về màn hình chính rồi mở game TFT, khung nổi vẫn ở trên game.
3. Kéo khung đi chỗ khác, chụm 2 ngón để đổi cỡ, vuốt sát cạnh để giấu tạm.
4. Bấm **Tắt HUD nổi** trong app để tắt.

Nếu khung nổi không hiện:
- Vào **Cài đặt › Cài đặt chung › Hình trong hình**, bật **“Tự động bắt đầu PiP”**.
- Bật HUD nổi **khi đang ở trong app** (không bật được khi app chạy nền).
- Khung nổi dùng một luồng âm thanh im lặng để sống khi chuyển app, **không tắt tiếng game**.

---

## 5. Hỏi AI (model chạy trong máy)

1. Bấm **Chế độ** để chọn: *Kế hoạch vòng*, *Kinh tế*, *Chọn lõi*, *Ai cầm đồ*, *Hỏi đáp*.
2. Bấm **Mẫu** để xem đúng định dạng, sửa số liệu theo ván của bạn (vòng, cấp, vàng, máu, shop...).
3. Bấm **HỎI MODEL**. Kết quả được dịch sang tiếng Việt dễ đọc; **Chép bản gốc** để lấy JSON.

Lưu ý: model chỉ biết TFT Set 19 (patch 19.1), đôi khi chọn carry / ghép đồ chưa chuẩn. Hãy đối chiếu với đội meta ở trên.

---

## 6. Câu hỏi thường gặp

**Chữ tiếng Việt bị lỗi thành ký tự lạ?** Đã sửa ở các bản sau v1.0.5. Hãy cài bản mới nhất trong Releases.

**Danh sách đội trống / báo lỗi cập nhật?** Kiểm tra mạng rồi bấm *Cập nhật meta*. Nếu một trang (lolchess hoặc MetaTFT) lỗi, app vẫn dùng trang còn lại và dữ liệu cũ đã lưu.

**Ảnh tướng không hiện?** Ảnh tải từ `cdn.lolchess.gg` và `cdn.metatft.com` lần đầu cần mạng, sau đó được lưu trong máy.

**Xoá dữ liệu học?** Xoá file `tft_coach_state.json` trong app **Tệp › Trên iPhone › TFT Coach**.

---

## 7. Cấu trúc mã nguồn

| File | Nội dung |
|---|---|
| `src/main.m` | Màn hình chính, nút, chế độ hỏi model. |
| `src/tft_meta_store.m` | Tải và đọc meta từ lolchess.gg (`__NEXT_DATA__`) và MetaTFT API, lưu bộ nhớ đệm. |
| `src/tft_comp_views.m` | Thẻ đội hình (ảnh tướng, sao, trang bị) và danh sách chọn đội. |
| `src/tft_pip_overlay.m` | HUD nổi bằng Picture-in-Picture. |
| `src/tft_hud_overlay.m` | Thẻ HUD và ảnh vẽ cho khung nổi. |
| `src/tft_comp_advisor.cpp` | Tư vấn giữ vàng / lên cấp / roll. |
| `src/tft_predictor.cpp` | Model dự đoán top 4 / thắng vòng, tự học. |
| `src/tft_engine.cpp` | Chạy model GGUF bằng llama.cpp (Metal). |
| `package.py` | Đóng gói IPA. |

## 8. Tự build

- **Tự động:** mỗi lần push lên nhánh `main`, GitHub Actions build IPA và tạo Release mới (`.github/workflows/build-ipa.yml`).
- **Bằng tay trên Linux (không cần Mac):** xem [BUILD.md](BUILD.md).
