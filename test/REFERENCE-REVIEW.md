# Kiểm tra thư viện Meta

Đây là thay đổi hiển thị cho danh sách Đội hình và cửa sổ chọn đội. Không đổi thứ tự đội, cách vào trang chi tiết hay cơ chế chọn đội. Chạm **ⓘ** để xem nguồn, phiên bản nếu có và lần cập nhật thành công của từng nguồn. Thời gian tải không bảo đảm nguồn đã cập nhật đúng bản game. Bản lưu cũ không có thời gian riêng sẽ hiển thị “chưa rõ” đến lần tải thành công tiếp theo. Hạng và Top 4 phản ánh dữ liệu tổng hợp, không phải xác suất thắng của cá nhân.

## Test độc lập, không cần đăng nhập hoặc tải model

Chạy ở thư mục gốc:

```sh
clang -std=c11 -Wall -Wextra -Werror -Isrc test/test_reference_state.c -o /tmp/test-tft-reference
/tmp/test-tft-reference
python3 test/review_notes.py
```

Test C kiểm tra trạng thái danh sách, ngày cũ/thiếu/sai, phạm vi thống kê và bố trí ảnh tướng. Test Python dùng **8 ví dụ giả lập**; không chạy OCR hay AI. Nó chỉ đối chiếu dữ kiện đã được người kiểm tra gắn nhãn sau trận, không đánh giá chiến thuật và không can thiệp vào ứng dụng.

Để kiểm tra thủ công, chọn một thông tin đã có trong ảnh sau trận và chép lại ba giá trị vào tệp JSON cục bộ **ngoài repo**, không kèm tên, ảnh hoặc mã người chơi. Mọi ô là chuỗi hoặc `null` nếu không thể xác minh. Không đoán chữ bị mờ. Chạy `python3 test/review_notes.py /đường/dẫn/ghi-chú.json`. Chương trình không truy cập mạng, không in lại giá trị đầu vào.

```json
[
  {"checked":"120","read":"12O","claim":"12O"},
  {"checked":"4.28","read":"4.28","claim":"3.28"},
  {"checked":null,"read":"7","claim":"7"}
]
```

- **checked**: dữ kiện tự xác minh. **read**: bản chép được. **claim**: dữ kiện được khẳng định trong câu trả lời.
- Dòng 1: dữ kiện đọc sai được lặp lại (`repeats_read_error`). Dòng 2: đọc đúng, câu trả lời khác dữ kiện (`answer_mismatch`). Dòng 3: không đủ bằng chứng (`unverified`).
- Nếu dữ kiện đọc sai nhưng câu trả lời lại khác bản đọc, cần kiểm tra thêm (`needs_review`). Không dùng các nhãn này làm số đo độ chính xác thực tế.

## Cần kiểm tra trên iPhone trước khi phát hành

1. Mở tab **Meta** và cửa sổ chọn đội ở cả hai ngôn ngữ. Kiểm tra cỡ chữ lớn, màn hình hẹp, VoiceOver và Giảm chuyển động.
2. Tìm từ không tồn tại: phải có **Xóa từ khóa**, không báo lỗi mạng. Chọn nguồn trống khi nguồn khác có dữ liệu: phải có **Xem tất cả nguồn**. Không có dữ liệu: **Thử lại**; nếu có sẵn các đội offline trong cửa sổ chọn, chúng vẫn nằm bên dưới.
3. Xác nhận nguồn, hạng, số trận nếu có. Mở **ⓘ** để so ngày từng nguồn, kéo xuống tải lại rồi đổi ngôn ngữ. Xác minh một nguồn cũ không bị đánh dấu mới chỉ vì nguồn khác tải thành công.
4. Chạm đội trong tab Meta vẫn mở chi tiết; trong cửa sổ chọn vẫn chọn đội và đóng. Không yêu cầu ghi màn hình cho các bước này.
