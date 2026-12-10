# TFT Coach (iOS)

> 🇻🇳 Tiếng Việt bên dưới · 🇬🇧 [English summary](#english)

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

## 2. Các màn hình

App có 2 tab ở dưới cùng và 1 **nút tròn nổi ✨**:

- **Tab “Đội hình”** – giống lolchess.gg thu nhỏ: danh sách đội meta có tier, ảnh tướng, sao, trang bị, số liệu. Chạm một đội để mở **trang chi tiết**.
- **Tab “HUD & AI”** – thẻ HUD, lời khuyên kinh tế, nút HUD nổi, hỏi model AI.
- **Nút ✨ nổi** – kéo đi đâu cũng được, tự bám mép. Bấm vào để mở ngay trang chi tiết của **đội đang theo**, đúng cấp hiện tại.
- Nút **EN / VI** ở góc trên: đổi **tiếng Anh / tiếng Việt** cho cả app và dữ liệu meta.

### Trang chi tiết đội (theo cấp)

- Đội hình cuối kèm ảnh, sao, trang bị.
- **Tab Lv5 · Lv6 · Lv7 · Lv8 · Lv9 · Lv10**: chạm để xem đội nên ra sân ở từng cấp, vòng nên lên cấp (vd *Lên Lv8 ở 4-2*) và cấp roll chính 🔥.
- **Bàn cờ lục giác 4×7** như trong game: mỗi tướng nằm đúng ô cần xếp (hàng trên cùng = hàng đầu gần địch), có ảnh, sao, 3 ô trang bị, viền màu theo giá. Bên dưới là lưới tướng có tên (tướng mới thêm có dấu **+**).
- **Gợi ý theo meta (từ ván của bạn)**: đọc Shop / Trên sàn / Hàng chờ trong khung nhập ở tab HUD & AI rồi ghi rõ **Mua** gì, **Bán** tướng ngoài đội nào, **Đưa lên sân** ai, **còn thiếu** ai cho cấp này, **dồn đồ** cho carry nào.
- **Cách đánh ở cấp này**: giữ vàng hay roll, ghép đồ cho ai, ai đứng hàng trước.
- **Hỏi AI cách đánh LvX**: model trong máy trả lời theo đúng đội và cấp đang xem.
- **Lộ trình theo vòng**: 1-1 đi chợ, 2-1 / 3-2 / 4-2 chọn lõi, vòng lên từng cấp, vòng bắt đầu roll 🔥, các lần đi chợ 2-4 / 3-4 / 4-4 / 5-4 — mỗi mốc có việc cần làm. HUD hiện **mốc kế tiếp** so với vòng bạn đang chơi.
- **Đi chợ: ưu tiên đồ** – tách đồ của carry/tank ra đồ thành phần, xếp theo mức cần (vd *Kiếm B.F. ×3*, *Găng Đấu Tập ×2*), có icon và ghi rõ dành cho tướng nào. Tới vòng đi chợ HUD tự nhắc 🎠.
- **Lõi gợi ý** có icon, tier (S/A/B) và mô tả; **Trang bị chủ lực** có icon từng món.
- Nút **Theo đội này** để HUD, cảnh báo và AI dùng đội này.

Dữ liệu theo cấp lấy từ MetaTFT (thống kê trận thật). Đội của lolchess được ghép với đội MetaTFT giống nhất; nếu không có, app tự ước lượng từ đội hình cuối.

### Tab HUD & AI

| Phần | Công dụng |
|---|---|
| **A− / A+** (góc phải trên) | Thu nhỏ / phóng to chữ toàn app. |
| **Thẻ HUD** (khung tối) | Gọn: tên đội, cấp + vòng lên cấp, lời khuyên vàng/roll, **bàn cờ lục giác có tướng đúng ô** kèm trang bị, dòng **gợi ý theo meta** (mua/bán/lên sân), quyết định AI, rank/vàng/máu. Chạm để mở trang theo cấp. |
| **Khung kinh tế** (xanh/cam) | Lời khuyên giữ vàng / lên cấp / roll theo đội đang theo. |
| **HUD nổi** | Bật khung nổi (Hình trong hình) để xem khi đang chơi game. |
| **🤖 Hỏi AI – Tự động** | AI tự hỏi theo đội đang theo + cấp + ván, chạy lại 3 giây sau mỗi lần bạn đổi cấp, đổi đội hoặc sửa ván. Câu trả lời đầy đủ hiện ngay dưới, câu ngắn hiện lên HUD và khung nổi. Nút **Hỏi lại ngay** để hỏi tức thì. Ô “Ván hiện tại” là tuỳ chọn. |
| **🤖 Hỏi AI – Nhập thủ công** | Chọn chế độ (Kế hoạch vòng, Kinh tế, Chọn lõi, Ai cầm đồ, Hỏi đáp), sửa ván rồi bấm **HỎI MODEL**. Phần “AI suy nghĩ” được ẩn, bấm **Xem AI suy nghĩ** khi cần. |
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

1. Trong tab HUD & AI bấm **HUD nổi**. Một khung nhỏ hiện lên góc màn hình, có ảnh tướng của cấp đang xem.
2. Vuốt về màn hình chính rồi mở game TFT, khung nổi vẫn ở trên game.
3. Bấm vào khung để hiện nút: **⏪ / ⏩ đổi cấp** (Lv giảm / tăng), **nút phóng to** để mở thẳng trang chi tiết theo cấp.
4. Kéo khung đi chỗ khác, chụm 2 ngón để đổi cỡ, vuốt sát cạnh để giấu tạm.
5. Bấm **Tắt HUD nổi** trong app để tắt.

iOS không cho app vẽ nút bấm đè lên game khác, nên khung nổi chỉ dùng được các nút có sẵn của Hình trong hình (tua, phóng to). Muốn xem đầy đủ thì bấm phóng to.

Nếu khung nổi không hiện:
- Vào **Cài đặt › Cài đặt chung › Hình trong hình**, bật **“Tự động bắt đầu PiP”**.
- Bật HUD nổi **khi đang ở trong app** (không bật được khi app chạy nền).
- Khung nổi dùng một luồng âm thanh im lặng để sống khi chuyển app, **không tắt tiếng game**.

---

## 5. Hỏi AI (model chạy trong máy)

1. Bấm **Chế độ** để chọn: *Kế hoạch vòng*, *Kinh tế*, *Chọn lõi*, *Ai cầm đồ*, *Hỏi đáp*.
2. Bấm **Mẫu** để xem đúng định dạng, sửa số liệu theo ván của bạn (vòng, cấp, vàng, máu, shop...).
3. Bấm **HỎI MODEL**. Câu hỏi gửi AI tự kèm đội meta đang theo, đội hình của cấp hiện tại và gợi ý mua/bán, để AI trả lời bám theo meta. Kết quả có thêm mục **📌 Theo meta đã chọn**. **Chép bản gốc** để lấy JSON.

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
| `src/tft_comp_views.m` | Thẻ đội hình (ảnh tướng, sao, trang bị) và danh sách đội. |
| `src/tft_coach_screen.m` | HUD vẽ ảnh tướng, trang chi tiết theo cấp Lv5–10, lõi gợi ý, nút nổi ✨. |
| `src/tft_lang.m` | Song ngữ Việt / Anh. |
| `src/tft_pip_overlay.m` | HUD nổi bằng Picture-in-Picture. |
| `src/tft_hud_overlay.m` | HUD chữ cho bản tweak dylib. |
| `src/tft_comp_advisor.cpp` | Tư vấn giữ vàng / lên cấp / roll. |
| `src/tft_predictor.cpp` | Model dự đoán top 4 / thắng vòng, tự học. |
| `src/tft_engine.cpp` | Chạy model GGUF bằng llama.cpp (Metal). |
| `package.py` | Đóng gói IPA. |

## 8. Tự build

- **Tự động:** mỗi lần push lên nhánh `main`, GitHub Actions build IPA và tạo Release mới (`.github/workflows/build-ipa.yml`).
- **Bằng tay trên Linux (không cần Mac):** xem [BUILD.md](BUILD.md).

---

<a id="english"></a>
## English

**TFT Coach** is an iPhone companion for Teamfight Tactics. It runs the **TFT-Qwen3-0.6B** model on-device and shows an **auto-updating meta** from lolchess.gg and MetaTFT.

- **Comps tab** – a mini lolchess.gg: meta comps with tiers, champion portraits, stars, items and stats. Tap a comp for its detail page.
- **Comp detail** – tabs **Lv5–Lv10** with a **4×7 hex board** showing exactly which hex each unit goes on (plus items and stars), meta buy/sell/field tips read from your game state, when to level (e.g. *Lv8 at 4-2*), main roll level 🔥, how-to-play tips, **Ask AI** for that level, recommended **augments** (icons, tiers) and **core items**. Tap **Follow** to use the comp everywhere.
- **HUD & AI tab** – a clean HUD with the comp, level, save/roll advice and the current level's champions; economy alerts; on-device AI. **Auto AI** writes a 1–2 sentence tip onto the HUD and PiP whenever you change level, comp or game state.
- **✨ floating button** – drag it anywhere; tap to open the followed comp at your current level.
- **Floating HUD (Picture in Picture)** – stays on top of TFT. Use the PiP skip buttons to change level, and the expand button to jump to the level coach.
- **EN / VI** button switches the whole app and meta data between English and Vietnamese.
- Meta refreshes on launch, when you return to the app and every 3 hours, and is cached for offline use.

Install: download `TFTCoach-Lite.ipa` from [Releases](https://github.com/iOSVNNews/TFTCoach/releases/latest) and sideload it (TrollStore, Sideloadly, ESign…). On first launch tap **Download model (610 MB)**. Requires iOS 15+.

Unofficial project, not affiliated with Riot Games.
