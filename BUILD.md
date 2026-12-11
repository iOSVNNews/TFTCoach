# Build TFT Coach on Linux (no Mac / Xcode)

Tools: clang 18, ld64.lld, cmake, ninja, Python 3 + Pillow.
SDK: `iPhoneOS16.5.sdk` from github.com/theos/sdks (set `IOS_SDK=/path/to/iPhoneOS16.5.sdk` or place at `sdks/iPhoneOS16.5.sdk`).
llama.cpp: github.com/ggml-org/llama.cpp, commit b0a74d5.

## Patches

1. SDK `Metal.framework/Headers/MTLDevice.h`: change `recommendedMaxWorkingSetSize`
   from `API_UNAVAILABLE(ios)` to `ios(16.0)` (the theos SDK header is wrong; the API exists on iOS 16+).
2. `ggml/src/ggml-metal/ggml-metal-device.m`: add `#include <mach/mach.h>` after `Foundation.h`.

## 1. Build Standalone iOS App (`TFTCoach.ipa` with PiP Floating HUD)

```bash
export IOS_SDK="${IOS_SDK:-$(pwd)/sdks/iPhoneOS16.5.sdk}"
cmake -S llama.cpp -B llama-ios -G Ninja -DCMAKE_TOOLCHAIN_FILE=ios-toolchain.cmake \
  -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON \
  -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_BLAS=OFF -DLLAMA_CURL=OFF -DLLAMA_OPENSSL=OFF \
  -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF -DLLAMA_BUILD_TOOLS=OFF -DLLAMA_BUILD_SERVER=OFF -DLLAMA_BUILD_COMMON=OFF
ninja -C llama-ios llama

mkdir -p out
T="--target=arm64-apple-ios15.0 -isysroot $IOS_SDK"
I="-Isrc -Illama.cpp/include -Illama.cpp/ggml/include"
clang   $T $I -fobjc-arc -fmodules -O2 -c src/main.m            -o out/main.o
clang   $T $I -fobjc-arc -fmodules -O2 -c src/compat.m          -o out/compat.o
clang   $T $I -fobjc-arc -fmodules -O2 -c src/tft_hud_overlay.m -o out/tft_hud_overlay.o
clang   $T $I -fobjc-arc -fmodules -O2 -c src/tft_pip_overlay.m -o out/tft_pip_overlay.o
clang   $T $I -fobjc-arc -fmodules -O2 -c src/tft_meta_store.m  -o out/tft_meta_store.o
clang   $T $I -fobjc-arc -fmodules -O2 -c src/tft_comp_views.m  -o out/tft_comp_views.o
clang   $T $I -fobjc-arc -fmodules -O2 -c src/tft_coach_screen.m -o out/tft_coach_screen.o
clang   $T $I -fobjc-arc -fmodules -O2 -c src/tft_lang.m        -o out/tft_lang.o
clang++ $T $I -std=c++17 -stdlib=libc++ -isystem $IOS_SDK/usr/include/c++/v1 -O2 -c src/tft_engine.cpp       -o out/tft_engine.o
clang++ $T $I -std=c++17 -stdlib=libc++ -isystem $IOS_SDK/usr/include/c++/v1 -O2 -c src/tft_predictor.cpp    -o out/tft_predictor.o
clang++ $T $I -std=c++17 -stdlib=libc++ -isystem $IOS_SDK/usr/include/c++/v1 -O2 -c src/tft_hook_bridge.cpp  -o out/tft_hook_bridge.o
clang++ $T $I -std=c++17 -stdlib=libc++ -isystem $IOS_SDK/usr/include/c++/v1 -O2 -c src/tft_comp_advisor.cpp -o out/tft_comp_advisor.o

clang++ $T -fuse-ld=lld -stdlib=libc++ -dead_strip \
  out/main.o out/compat.o out/tft_hud_overlay.o out/tft_pip_overlay.o out/tft_meta_store.o out/tft_comp_views.o out/tft_coach_screen.o out/tft_lang.o \
  out/tft_engine.o out/tft_predictor.o out/tft_hook_bridge.o out/tft_comp_advisor.o \
  llama-ios/src/libllama.a llama-ios/ggml/src/libggml.a llama-ios/ggml/src/ggml-metal/libggml-metal.a \
  llama-ios/ggml/src/libggml-cpu.a llama-ios/ggml/src/libggml-base.a \
  -framework UIKit -framework Foundation -framework Metal -framework MetalKit -framework Accelerate \
  -framework CoreGraphics -framework QuartzCore -framework AVFoundation -framework AVKit \
  -framework CoreMedia -framework CoreVideo -framework UserNotifications \
  -Wl,-adhoc_codesign -o out/TFTCoach

python3 package.py   # makes out/ipa/TFTCoach-Lite.ipa (and TFTCoach-Full.ipa if model exists)
```

## 2. Build Optional Tweak Overlay Dylib (`TFTCoachTweak.dylib`)

For jailbroken / TrollStore environments where an external game-memory provider registers via
`tft_hook_register_provider()` in `src/tft_hook_bridge.h`:

```bash
clang   $T $I -fobjc-arc -fmodules -O2 -c src/tft_tweak_entry.m -o out/tft_tweak_entry.o
clang++ $T -shared -fuse-ld=lld -stdlib=libc++ -dead_strip \
  out/tft_tweak_entry.o out/compat.o out/tft_hud_overlay.o \
  out/tft_engine.o out/tft_predictor.o out/tft_hook_bridge.o out/tft_comp_advisor.o \
  llama-ios/src/libllama.a llama-ios/ggml/src/libggml.a llama-ios/ggml/src/ggml-metal/libggml-metal.a \
  llama-ios/ggml/src/libggml-cpu.a llama-ios/ggml/src/libggml-base.a \
  -framework UIKit -framework Foundation -framework Metal -framework MetalKit -framework Accelerate \
  -framework CoreGraphics -framework QuartzCore \
  -Wl,-install_name,@rpath/TFTCoachTweak.dylib -Wl,-adhoc_codesign -o out/TFTCoachTweak.dylib
```

## 3. Host Unit Tests (C++17)

```bash
g++ -std=c++17 -Wall -Wextra -Isrc src/tft_predictor.cpp src/tft_hook_bridge.cpp src/tft_comp_advisor.cpp test/test_predictor.cpp -o out/test_predictor
./out/test_predictor
```

`src/compat.m` supplies `__isPlatformVersionAtLeast`, which Xcode's compiler-rt normally provides.


## Live đọc màn hình (TFTScreenReader.appex)

```sh
xcrun --sdk iphoneos clang $T $I -fobjc-arc -fmodules -O2 -c src/tft_screen_link.m -o out/tft_screen_link.o
# thêm out/tft_screen_link.o và -framework ReplayKit khi link TFTCoach
xcrun --sdk iphoneos clang $T -fobjc-arc -fmodules -fapplication-extension -O2 src/tft_broadcast.m \
  -e _NSExtensionMain -framework Foundation -framework ReplayKit -framework Vision \
  -framework CoreMedia -framework CoreVideo -framework ImageIO -o out/TFTScreenReader
```
`package.py` tự đặt extension vào `TFTCoach.app/PlugIns/TFTScreenReader.appex`.
