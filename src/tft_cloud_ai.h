// Nguồn AI cho TFT Coach: model có sẵn trong máy hoặc AI đám mây qua API key
// (OpenAI GPT, Google Gemini, Anthropic Claude, xAI Grok).
// Khi nhập key, app lấy danh sách model của tài khoản và tự chọn model cao nhất.
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, TFTAIProvider) {
    TFTAIProviderLocal = 0,
    TFTAIProviderOpenAI = 1,
    TFTAIProviderGemini = 2,
    TFTAIProviderClaude = 3,
    TFTAIProviderGrok = 4,
    TFTAIProviderCustom = 5,   // máy chủ tương thích OpenAI do người dùng tự thêm (OpenRouter, DeepSeek, Groq, Ollama…)
};

extern NSString *const TFTAISourceChangedNotification;
extern NSString *const TFTLocalModelChangedNotification;   // đổi model .gguf trong máy

@interface TFTCloudAI : NSObject
+ (TFTAIProvider)provider;
+ (void)setProvider:(TFTAIProvider)p;
+ (NSString *)nameFor:(TFTAIProvider)p;
+ (NSString *)keyFor:(TFTAIProvider)p;
+ (void)setKey:(NSString *)key for:(TFTAIProvider)p;
+ (NSString *)modelFor:(TFTAIProvider)p;
+ (void)setModel:(NSString *)model for:(TFTAIProvider)p;
+ (NSArray<NSString *> *)rankedModelsFor:(TFTAIProvider)p;
// Địa chỉ máy chủ của nguồn Tuỳ chỉnh, vd https://openrouter.ai/api/v1
+ (NSString *)customBaseURL;
// Model nhẹ nhanh nhất trong danh sách dùng được (Flash, mini, Haiku…).
+ (NSString *)fastestModelFor:(TFTAIProvider)p;
+ (void)setCustomBaseURL:(NSString *)url;
// Dòng ngắn mô tả nguồn đang dùng, ví dụ "Gemini · gemini-3-pro".
+ (NSString *)summary;
// Đang dùng AI đám mây và đã có key.
+ (BOOL)active;
// Lấy danh sách model của tài khoản, xếp từ cao xuống thấp, lưu lại và chọn model cao nhất.
+ (void)fetchModelsFor:(TFTAIProvider)p key:(NSString *)key completion:(void (^)(NSArray<NSString *> *ranked, NSString *error))done;
// Gửi câu hỏi tới AI đám mây đang chọn. Nếu model không dùng được, tự thử model kế tiếp.
+ (void)generateSystem:(NSString *)system prompt:(NSString *)prompt completion:(void (^)(NSString *text, NSString *error))done;
// Lời đáp dài (vd dịch hàng loạt), dùng model nhanh của nguồn đang chọn.
+ (void)generateLongSystem:(NSString *)system prompt:(NSString *)prompt maxTokens:(NSInteger)maxTokens completion:(void (^)(NSString *text, NSString *error))done;
@end

// Màn hình chọn nguồn AI.
@interface TFTAISourceViewController : UITableViewController
@end
