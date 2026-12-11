# Kiểm tra dữ liệu TFT bằng WQFiles

Phép thử này so sánh hai bản sao dữ liệu mà WQFiles xuất ra. Nó chỉ đọc tệp,
không giải nén, sửa hay xóa dữ liệu, và không thay đổi IPA hoặc mã game.

## Cách chạy

1. Khi TFT đang ở sảnh và không trong trận, dùng WQFiles tạo bản sao dữ liệu
   của TFT rồi xuất bản sao đó thành ZIP, ví dụ `before.zip`.
2. Chơi xong một trận bình thường. Đợi TFT trở lại sảnh hoặc thoát game, rồi
   tạo bản sao thứ hai, ví dụ `after.zip`.
3. Chép hai ZIP sang máy tính Windows có PowerShell và chạy từ thư mục repo:

   ```powershell
   powershell -NoProfile -ExecutionPolicy Bypass -File test/compare_wq_snapshots.ps1 before.zip after.zip
   ```

   Có thể truyền hai thư mục đã giải nén thay cho ZIP.

Không cần chuyển khỏi TFT khi đang trong trận để chụp bản sao; phép thử này
chỉ tìm dữ liệu được lưu giữa các phiên, không đọc trạng thái trong RAM.

## Cách hiểu kết quả

- `Tệp mới`, `Tệp đổi nội dung`, `Tệp không còn` cho biết dữ liệu trên đĩa đã
  thay đổi giữa hai lần sao lưu.
- Thay đổi ở log, cache, cài đặt hoặc lịch sử sau trận chưa chứng minh có luồng
  trạng thái trực tiếp cho provider.
- WQFiles sao lưu Documents và Library; thư mục `tmp` bị bỏ qua. Kết quả không
  thể loại trừ dữ liệu tạm thời hay dữ liệu chỉ tồn tại trong bộ nhớ.
- Script đọc toàn bộ nội dung để tính SHA-256, nhưng chỉ in tên tệp và kích
  thước, không in nội dung hoặc gửi dữ liệu qua mạng.

Để tự kiểm tra bộ so sánh với dữ liệu mẫu:

```powershell
powershell -NoProfile -File test/test_compare_wq_snapshots.ps1
```
