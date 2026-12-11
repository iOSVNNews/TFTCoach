#import "tft_brand.h"

static const unsigned char kB1[] = {0x98, 0xc8, 0x48, 0x06, 0x39, 0x2e, 0xd2, 0xc5, 0xb2, 0x5b, 0x17, 0x87, 0xfa, 0xf3, 0xe8, 0xe3, 0x89, 0xbe, 0xb9, 0xbc, 0x8e};
static const unsigned char kB2[] = {0xce, 0xfb, 0x92, 0x98, 0x95};
static const unsigned int kH1 = 0x534fc720;
static const unsigned int kH2 = 0xb36682ba;

static unsigned int Fnv(const unsigned char *p, size_t n) {
    unsigned int h = 0x811C9DC5u;
    for (size_t i = 0; i < n; i++) { h ^= p[i]; h *= 0x01000193u; }
    return h;
}

static NSString *Decode(const unsigned char *src, size_t n, unsigned char k0, unsigned char step, unsigned int *outHash) {
    unsigned char buf[64] = {0};
    size_t m = n < sizeof(buf) - 1 ? n : sizeof(buf) - 1;
    for (size_t i = 0; i < m; i++) buf[i] = src[i] ^ (unsigned char)(k0 + i * step);
    if (outHash) *outHash = Fnv(buf, m);
    NSString *s = [[NSString alloc] initWithBytes:buf length:m encoding:NSUTF8StringEncoding];
    memset(buf, 0, sizeof(buf));
    return s ?: @"";
}

NSString *TFTBrand(void) { return Decode(kB1, sizeof(kB1), 0x5A, 7, NULL); }
NSString *TFTBrandShort(void) { return Decode(kB2, sizeof(kB2), 0xA7, 13, NULL); }

BOOL TFTBrandOK(void) {
    unsigned int a = 0, b = 0;
    NSString *s1 = Decode(kB1, sizeof(kB1), 0x5A, 7, &a);
    NSString *s2 = Decode(kB2, sizeof(kB2), 0xA7, 13, &b);
    return a == kH1 && b == kH2 && [s1 rangeOfString:s2].location != NSNotFound;
}
