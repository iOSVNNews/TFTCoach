// Runtime helpers that Xcode's compiler-rt normally provides for @available checks.
#import <Foundation/Foundation.h>
#include <stdint.h>

int32_t __isOSVersionAtLeast(int32_t major, int32_t minor, int32_t subminor);
int32_t __isPlatformVersionAtLeast(uint32_t platform, uint32_t major, uint32_t minor, uint32_t subminor);

int32_t __isOSVersionAtLeast(int32_t major, int32_t minor, int32_t subminor) {
    NSOperatingSystemVersion v = {major, minor, subminor};
    return [NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:v] ? 1 : 0;
}

int32_t __isPlatformVersionAtLeast(uint32_t platform, uint32_t major, uint32_t minor, uint32_t subminor) {
    (void)platform;
    return __isOSVersionAtLeast((int32_t)major, (int32_t)minor, (int32_t)subminor);
}
