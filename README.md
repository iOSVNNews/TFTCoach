<div align="center">

<img src="assets/icon.png" width="128" alt="TFT Coach icon" />

# TFT Coach

**Trợ lý Đấu Trường Chân Lý trên iPhone: AI chạy ngay trong máy, meta luôn mới, HUD nổi khi đang chơi.**

[![Release](https://img.shields.io/github/v/release/iOSVNNews/TFTCoach?style=flat-square&color=8b5cf6&label=release)](https://github.com/iOSVNNews/TFTCoach/releases/latest)
[![Build](https://img.shields.io/github/actions/workflow/status/iOSVNNews/TFTCoach/build-ipa.yml?branch=main&style=flat-square&label=build)](https://github.com/iOSVNNews/TFTCoach/actions)
![iOS](https://img.shields.io/badge/iOS-15%2B-0ea5e9?style=flat-square&logo=apple&logoColor=white)
![TFT](https://img.shields.io/badge/TFT-Set%2019-f59e0b?style=flat-square)
![Language](https://img.shields.io/badge/lang-Ti%E1%BA%BFng%20Vi%E1%BB%87t%20%7C%20English-22c55e?style=flat-square)

[**Tải bản mới nhất**](https://github.com/iOSVNNews/TFTCoach/releases/latest) · [Hướng dẫn](#-hướng-dẫn-sử-dụng) · [Câu hỏi thường gặp](#-câu-hỏi-thường-gặp) · [English](#-english)

</div>

---

## ✦ Giới thiệu

**TFT Coach** là app đồng hành khi chơi TFT. App gom ba thứ vào một chỗ:

- **Meta mới nhất** lấy tự động từ [lolchess.gg](https://lolchess.gg/meta) và [MetaTFT](https://www.metatft.com/comps): đội hình, tướng, trang bị, lõi, số liệu trận.
- **Hướng dẫn theo cấp và theo vòng:** đội hình ra sân ở từng cấp Lv5–Lv10, ô xếp tướng trên bàn cờ, khi nào lên cấp, khi nào roll, đi chợ lấy đồ gì.
- **AI chạy ngay trên iPhone** (model TFT-Qwen3-0.6B qua llama.cpp và Metal), không cần mạng, trả lời bám theo đội hình đang theo.

## ✦ Tính năng

| | Tính năng | Mô tả |
|:-:|---|---|
| 🧭 | **Đội hình meta** | Danh sách kiểu lolchess: tier S/A/B/C, ảnh tướng, sao, trang bị, hạng trung bình, tỉ lệ top 4. Lọc theo nguồn, tìm theo tên tướng. |
| ⬢ | **Bàn cờ lục giác 4×7** | Xếp từng tướng đúng ô như trong game, có viền màu theo giá, sao và 3 ô đồ. |
| 📈 | **Theo cấp Lv5 → Lv10** | Đội ra sân ở mỗi cấp (tướng mới có dấu **+**), vòng nên lên cấp, cấp roll chính, cách đánh. |
| 🗓 | **Lộ trình theo vòng** | 1-1 → 5-4: đi chợ, chọn lõi, lên cấp, roll. HUD nhắc mốc kế tiếp. |
| 🎠 | **Đi chợ ưu tiên** | Tách đồ của carry và tank ra đồ thành phần, xếp theo mức cần, ghi rõ dành cho ai. |
| ✨ | **Lõi gợi ý** | Icon, tier và mô tả lõi hợp với đội. |
| 🤖 | **AI trong máy** | Tự động hỏi khi sang vòng mới, đổi cấp hoặc đổi đội (vòng, vàng, cấp lấy từ Live). Câu trả lời bám đội meta đang theo và hiện lên HUD. |
| 🛒 | **Gợi ý mua bán** | Đọc shop, sàn, hàng chờ: mua gì, bán tướng ngoài đội nào, đưa ai lên sân, dồn đồ cho ai. |
| 📡 | **Live đọc màn hình** | Bấm **Bắt đầu Live**, chọn *TFT Coach Live*. App đọc chữ trên màn hình game (vòng, vàng, cấp) bằng OCR của iOS và tự cập nhật HUD. Không sửa game, không đọc bộ nhớ game. |
| 🛒 | **Đọc shop qua Live** | Đọc tên 5 tướng trong shop: báo **Mua** tướng của đội, **Giữ chặn** carry của đội meta mạnh khác khi dư vàng (≥ 50). |
| 💰 | **Lãi vàng thời gian thực** | Lãi hiện tại, vàng dự kiến vòng sau (5 cơ bản + lãi + chuỗi thắng/thua), còn thiếu bao nhiêu tới mốc lãi kế tiếp. |
| 🥇 | **Hạng & đối thủ** | Đọc danh sách người chơi bên phải: bạn đang **Top mấy**, còn bao nhiêu máu, và **đoán sẽ gặp top mấy** ở vòng sau kèm % (ước tính theo luật không gặp lại đối thủ vừa đấu). |
| ✨ | **Chọn thẻ lõi** | Lúc chọn lõi, Live đọc tên 3 thẻ và khuyên chọn thẻ hợp đội đang theo, nếu không có thì theo bậc S/A/B của MetaTFT. |
| 🔨 | **Tab Build** | Kéo tướng thả vào ô trên bàn cờ lục giác, kéo trang bị (thường / Ánh Sáng / Tạo Tác / Ấn) thả lên tướng, kéo tướng ra ngoài để bỏ, chọn lõi, lưu nhiều đội. Bấm *Theo đội này* là HUD và AI hướng dẫn theo đội của bạn (mượn lịch lên cấp, roll, lõi của đội meta gần giống nhất). |
| 🏆 | **Thành tích thật** | Live tự ghi thắng/thua từng vòng và hạng cuối trận. HUD hiện tỉ lệ thắng ván này, hạng trung bình, % Top 4, số lần Top 1. |
| 🎠 | **Vòng đi chợ** | Tới vòng 2-4, 3-4, 4-4… HUD chuyển sang chế độ đi chợ: đồ nên lấy theo thứ tự, tướng nên bắt; AI trả lời riêng cho lượt chọn. |
| 🎮 | **Ván của bạn** | Nhập nhanh vòng, cấp, vàng, máu bằng nút ± và chạm ảnh tướng để đánh dấu Trên sàn / Hàng chờ / Shop (giữ lâu để đổi sao). Lời khuyên, HUD và AI cập nhật ngay. |
| 💰 | **Kinh tế real-time** | Giữ vàng, lên cấp, slow roll hay roll xuống theo kiểu đội (Fast 8 / Reroll). Có rung và thông báo. |
| 🪟 | **HUD nổi (PiP)** | Khung nổi trên game: đội, cấp, bàn cờ, lời khuyên, câu AI. Nút tua để đổi cấp. |
| 🌐 | **Song ngữ** | Tiếng Việt và English cho cả giao diện lẫn dữ liệu meta. |

## ✦ Cài đặt

1. Mở trang [**Releases**](https://github.com/iOSVNNews/TFTCoach/releases/latest), tải **`TFTCoach.ipa`**.
2. Cài bằng **TrollStore**, **Sideloadly** hoặc **ESign**.
3. Mở app, sang tab **HUD & AI**, bấm **Tải model (610 MB)**. Chỉ tải một lần, nhớ giữ app mở.
   > Cách khác: bấm **Chọn file model (.gguf)** và chọn file `tft-qwen3-0.6b-q8_0.gguf` trong app Tệp.
4. Yêu cầu **iOS 15 trở lên**. Máy có GPU Metal chạy nhanh hơn; máy cũ tự chuyển sang CPU.

| File trong Release | Dùng cho |
|---|---|
| `TFTCoach.ipa` | App chính. Đây là file bạn cần. |

## ✦ Hướng dẫn sử dụng

### 1. Tab **Đội hình**
Danh sách đội meta mới nhất. Kéo xuống để cập nhật, gõ tên tướng để tìm, chạm một đội để mở **trang chi tiết**.

### 2. Trang chi tiết đội
- **Đội hình theo cấp:** chạm **Lv5 · 6 · 7 · 8 · 9 · 10** để xem bàn cờ của từng cấp.
- **Cách đánh ở cấp này** và **Gợi ý theo meta** (từ ván bạn nhập).
- **Hỏi AI cách đánh LvX:** AI trả lời theo đúng đội và cấp.
- **Lộ trình theo vòng**, **Đi chợ: ưu tiên đồ**, **Lõi gợi ý**, **Trang bị chủ lực**.
- Bấm **Theo đội này** để HUD, cảnh báo và AI dùng đội đó.

### 3. Tab **HUD & AI**
- **Trạng thái tự nhận:** HUD hiện *Sảnh chờ*, *Đang tìm trận*, *Đã tìm thấy trận*, *Đang vào trận* hoặc *Trong trận*. AI chỉ hướng dẫn khi đã vào trận. Vòng, cấp, vàng không nhập tay nữa, chỉ lấy từ Live.
- **Live đọc màn hình:** ở mục *Ván của bạn*, bấm **Bắt đầu Live đọc màn hình** → chọn **TFT Coach Live** → **Bắt đầu phát**, rồi mở game và bật **HUD nổi**. Cứ khoảng 1 giây app đọc vòng, vàng, cấp một lần và tự điền vào bảng. Muốn dừng thì bấm chấm đỏ trên thanh trạng thái. Dòng *OCR* nhỏ hiện chữ app đọc được để dễ kiểm tra. Khi đang Live, **AI tự động vẫn chạy lúc bạn ở trong game** (chuyển sang CPU vì iOS không cho dùng GPU khi app ở nền), hỏi lại mỗi khi sang vòng mới hoặc đổi cấp, và đưa câu trả lời lên HUD nổi.
- **Ván của bạn:** chỉnh **Vòng / Cấp / Vàng / Máu** bằng nút ±, chọn **Trên sàn · Hàng chờ · Shop** rồi chạm ảnh tướng để đánh dấu, giữ lâu để đổi số sao. Vòng, vàng, cấp có thể tự điền bằng Live. Tướng trên sàn, hàng chờ và máu thì bạn chạm để nhập.
- **Thẻ HUD:** đội, cấp + vòng lên cấp, lời khuyên kinh tế, bàn cờ, mốc kế tiếp, câu AI, rank/vàng/máu. Chạm để mở trang theo cấp.
- **HUD nổi**, **Báo**, **Thắng / Thua / Ghi trận** (giúp model dự đoán top 4 học theo bạn).
- **Hỏi AI:** AI tự chạy, không cần gõ gì. Bấm **Hỏi lại ngay** nếu muốn hỏi lại.

### 4. Nút nổi ⬢
Kéo đi đâu cũng được, tự bám mép. Chạm để mở ngay trang chi tiết của đội đang theo, đúng cấp hiện tại.

### 5. HUD nổi khi đang chơi
1. Trong tab HUD & AI, bấm **HUD nổi**.
2. Vuốt về màn hình chính, mở TFT. Khung nổi nằm trên game.
3. Chạm khung nổi: **⏪ / ⏩** đổi cấp, **phóng to** để mở trang theo cấp.

> iOS không cho app vẽ nút riêng đè lên game khác và không cho chạy GPU khi app ở nền. Vì vậy khi đang trong game, khung nổi chỉ dùng các nút có sẵn của Hình trong hình, và AI viết câu mới khi bạn quay lại app.

## ✦ Nguồn dữ liệu

| Nguồn | Lấy gì | Cập nhật |
|---|---|---|
| [lolchess.gg/meta](https://lolchess.gg/meta) | Đội đề xuất, vị trí xếp, trang bị, lõi | Khi mở app, khi quay lại app, mỗi 3 giờ |
| [MetaTFT](https://www.metatft.com/comps) | Số liệu trận, đội theo cấp, vòng lên cấp, cấp roll, lõi theo tier | Như trên; chi tiết từng đội lưu 6 giờ |
| [Release model](https://github.com/iOSVNNews/TFTCoach/releases/tag/model) | Model AI TFT-Qwen3-0.6B (GGUF) | Tải một lần |

Dữ liệu được lưu lại trong máy, nên **không có mạng vẫn xem được** lần tải gần nhất.

## ✦ Câu hỏi thường gặp

<details>
<summary><b>Khung nổi không hiện?</b></summary>

Vào **Cài đặt › Cài đặt chung › Hình trong hình**, bật **Tự động bắt đầu**. Bật HUD nổi khi đang ở trong app.
</details>

<details>
<summary><b>Danh sách đội trống hoặc báo lỗi cập nhật?</b></summary>

Kiểm tra mạng rồi bấm **Cập nhật meta**. Nếu một nguồn lỗi, app vẫn dùng nguồn còn lại và dữ liệu đã lưu.
</details>

<details>
<summary><b>Chữ quá to hoặc quá nhỏ?</b></summary>

Dùng nút **A− / A+** ở góc trên bên phải.
</details>

<details>
<summary><b>Xoá dữ liệu học của model dự đoán?</b></summary>

Xoá file `tft_coach_state.json` trong **Tệp › Trên iPhone › TFT Coach**.
</details>

## ✦ Kiến trúc

```mermaid
flowchart LR
    A[lolchess.gg] --> S[TFTMetaStore<br/>cache + auto update]
    B[MetaTFT API] --> S
    S --> L[Tab Đội hình]
    S --> D[Trang chi tiết<br/>Lv5–10 · vòng · đi chợ · lõi]
    S --> H[HUD + PiP]
    M[(Model GGUF)] --> E[tft_engine<br/>llama.cpp · Metal]
    E --> AI[Hỏi AI<br/>Tự động · Thủ công]
    AI --> H
    C[tft_comp_advisor<br/>kinh tế] --> H
```

| File | Vai trò |
|---|---|
| `src/main.m` | Màn hình HUD & AI, tab, model, Hỏi AI tự động |
| `src/tft_meta_store.m` | Tải, đọc, lưu meta từ lolchess.gg và MetaTFT; đội theo cấp, vị trí ô, đồ thành phần |
| `src/tft_comp_views.m` | Thẻ đội, ô tướng, danh sách đội, icon và hiệu ứng |
| `src/tft_coach_screen.m` | HUD vẽ tay, bàn cờ lục giác, trang chi tiết, lộ trình vòng, đi chợ, gợi ý mua bán, nút nổi |
| `src/tft_pip_overlay.m` | HUD nổi bằng Picture-in-Picture |
| `src/tft_comp_advisor.cpp` | Luật kinh tế: giữ vàng / lên cấp / roll |
| `src/tft_predictor.cpp` | Model dự đoán top 4, tự học |
| `src/tft_engine.cpp` | Chạy model GGUF bằng llama.cpp |
| `src/tft_lang.m` | Song ngữ Việt / Anh |
| `package.py` | Vẽ icon và đóng gói IPA |

## ✦ Build

- **Tự động:** mỗi lần push lên `main`, [GitHub Actions](.github/workflows/build-ipa.yml) build trên macOS và tạo Release mới có file `TFTCoach.ipa`.
- **Bằng tay trên Linux (không cần Mac):** xem [BUILD.md](BUILD.md).

## ✦ Bản quyền

TFT Coach © iOSVN. Dấu bản quyền được mã hoá trong app và tự kiểm tra khi chạy; bản bị sửa dấu này sẽ báo *bản bị sửa đổi* và tắt AI. Phần gốc model/engine vẫn ghi công tác giả ở mục Ghi công.

## ✦ Ghi công

- Model **TFT-Qwen3-0.6B** (Apache-2.0): tải ở [Release model](https://github.com/iOSVNNews/TFTCoach/releases/tag/model).
- Suy luận: [ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp) (MIT).
- Dữ liệu meta: [lolchess.gg](https://lolchess.gg) và [MetaTFT](https://www.metatft.com).
- Font chữ: [Open Sans](https://github.com/googlefonts/opensans) (SIL Open Font License, kèm trong `assets/fonts/OFL.txt`).

> Dự án không chính thức, không liên kết với Riot Games, lolchess.gg hay MetaTFT. Teamfight Tactics là thương hiệu của Riot Games, Inc.

---

## ✦ English

**TFT Coach** is an iPhone companion for Teamfight Tactics. It runs the **TFT-Qwen3-0.6B** model on-device and keeps an **auto-updating meta** from lolchess.gg and MetaTFT.

**Highlights**
- **Meta comps** in a mini lolchess.gg list: tiers, portraits, stars, items, placement stats.
- **4×7 hex board** showing exactly where each unit goes, per level **Lv5–Lv10**, with timings and the main roll level.
- **Round-by-round plan** (carousels, augments, level-ups, roll-downs) and **carousel priority** by component.
- **On-device AI** that runs automatically (round, gold and level come from Live), grounded in the comp you follow, plus buy/sell/field tips read from your game state.
- **Real-time economy** advice, a **floating HUD** (Picture in Picture) over the game, and a full **Vietnamese / English** UI.

**Install:** download `TFTCoach.ipa` from [Releases](https://github.com/iOSVNNews/TFTCoach/releases/latest), sideload it (TrollStore, Sideloadly, ESign…), then tap **Download model (610 MB)** on first launch. Requires iOS 15+.

Unofficial project, not affiliated with Riot Games.
