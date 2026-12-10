#import "tft_lang.h"
#import "tft_comp_advisor.h"

NSString *const TFTLanguageChangedNotification = @"TFTLanguageChangedNotification";

static int gLang = -1;  // -1 chưa đọc, 0 vi, 1 en

BOOL TFTIsEnglish(void) {
    if (gLang < 0) {
        NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
        NSString *saved = [ud stringForKey:@"appLanguage"];
        if (saved.length) {
            gLang = [saved isEqualToString:@"en"] ? 1 : 0;
        } else {
            NSString *pref = NSLocale.preferredLanguages.firstObject.lowercaseString ?: @"vi";
            gLang = [pref hasPrefix:@"vi"] ? 0 : 1;
        }
        tft_set_language_en(gLang == 1);
    }
    return gLang == 1;
}

void TFTSetEnglish(BOOL english) {
    gLang = english ? 1 : 0;
    tft_set_language_en(english);
    [NSUserDefaults.standardUserDefaults setObject:(english ? @"en" : @"vi") forKey:@"appLanguage"];
    [NSNotificationCenter.defaultCenter postNotificationName:TFTLanguageChangedNotification object:nil];
}

NSString *TFTL(NSString *vi, NSString *en) { return TFTIsEnglish() ? en : vi; }

NSString *TFTLangCode(void) { return TFTIsEnglish() ? @"en" : @"vi"; }
