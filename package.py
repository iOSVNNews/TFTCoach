import math, os, plistlib, shutil, sys, zipfile
from PIL import Image, ImageDraw, ImageFilter, ImageFont

BASE = os.path.dirname(os.path.abspath(__file__))
BIN = os.environ.get("TFTCOACH_BIN", os.path.join(BASE, "out", "TFTCoach"))
MODEL = os.environ.get("TFTCOACH_MODEL", os.path.join(BASE, "dl", "tft-qwen3-0.6b-q8_0.gguf"))
OUT = os.environ.get("TFTCOACH_OUT", os.path.join(BASE, "out", "ipa"))
STAGE = os.environ.get("TFTCOACH_STAGE", os.path.join(BASE, "out", "stage"))
os.makedirs(OUT, exist_ok=True)


def load_font(size):
    for p in (
        "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
        "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
        "C:/Windows/Fonts/arialbd.ttf",
    ):
        if os.path.exists(p):
            return ImageFont.truetype(p, size)
    return ImageFont.load_default()


def lerp(a, b, t): return tuple(int(a[i] + (b[i] - a[i]) * t) for i in range(3))

def gradient(size, c1, c2, c3):
    # diagonal 3-stop gradient
    base = Image.new('RGB', (size, size))
    px = base.load()
    for y in range(size):
        for x in range(size):
            t = (x + y) / (2.0 * (size - 1))
            px[x, y] = lerp(c1, c2, t * 2) if t < 0.5 else lerp(c2, c3, (t - 0.5) * 2)
    return base

def hexagon(cx, cy, r, rot=-90):
    return [(cx + r * math.cos(math.radians(rot + 60 * k)), cy + r * math.sin(math.radians(rot + 60 * k))) for k in range(6)]

def star4(cx, cy, r, inner=0.28):
    pts = []
    for k in range(8):
        a = math.radians(-90 + 45 * k)
        rr = r if k % 2 == 0 else r * inner
        pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    return pts

def icon(size):
    """Icon hiện đại: nền gradient tím-xanh, khiên lục giác vàng, ngôi sao AI phát sáng."""
    S = 1024 * 2
    # background
    bg = gradient(256, (58, 30, 130), (16, 18, 52), (6, 110, 150)).resize((S, S), Image.BICUBIC)
    # radial glow in center
    glow = Image.new('L', (S, S), 0)
    d = ImageDraw.Draw(glow)
    d.ellipse([S * 0.18, S * 0.14, S * 0.82, S * 0.78], fill=150)
    glow = glow.filter(ImageFilter.GaussianBlur(S * 0.12))
    bg = Image.composite(Image.new('RGB', (S, S), (120, 90, 255)), bg, glow.point(lambda v: int(v * 0.55)))

    cx, cy = S / 2, S / 2
    layer = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    # honeycomb of small hexes (board feel)
    r_small = S * 0.085
    w = r_small * math.sqrt(3)
    for row in range(-3, 4):
        for col in range(-4, 5):
            x = cx + col * w + (w / 2 if row % 2 else 0)
            y = cy + row * r_small * 1.5
            dist = math.hypot(x - cx, y - cy)
            if dist > S * 0.40: continue
            a = max(0, int(70 - dist / S * 150))
            d.polygon(hexagon(x, y, r_small * 0.9), outline=(170, 200, 255, a), width=int(S * 0.004))
    # big hex shield: gold ring
    R = S * 0.33
    ring = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    rd = ImageDraw.Draw(ring)
    rd.polygon(hexagon(cx, cy, R), fill=(255, 205, 90, 255))
    rd.polygon(hexagon(cx, cy, R * 0.86), fill=(0, 0, 0, 0))
    # gold gradient on ring
    goldgrad = gradient(128, (255, 236, 160), (240, 170, 60), (190, 110, 30)).resize((S, S))
    ring_rgb = Image.composite(goldgrad, Image.new('RGB', (S, S)), ring.split()[3])
    ring = Image.merge('RGBA', (*ring_rgb.split(), ring.split()[3]))
    # inner glass
    inner = Image.new('RGBA', (S, S), (0, 0, 0, 0))
    idr = ImageDraw.Draw(inner)
    idr.polygon(hexagon(cx, cy, R * 0.86), fill=(18, 20, 52, 235))
    # ring glow shadow
    shadow = Image.new('L', (S, S), 0)
    ImageDraw.Draw(shadow).polygon(hexagon(cx, cy, R * 1.02), fill=255)
    shadow = shadow.filter(ImageFilter.GaussianBlur(S * 0.03))
    out = bg.convert('RGBA')
    out = Image.alpha_composite(out, layer)
    out = Image.alpha_composite(out, Image.merge('RGBA', (*Image.new('RGB', (S, S), (255, 180, 60)).split(), shadow.point(lambda v: int(v * 0.45)))))
    out = Image.alpha_composite(out, inner)
    out = Image.alpha_composite(out, ring)
    # sparkle: big 4-point star with cyan->white glow
    st = Image.new('L', (S, S), 0)
    ImageDraw.Draw(st).polygon(star4(cx, cy - S * 0.01, R * 0.62, 0.24), fill=255)
    st_glow = st.filter(ImageFilter.GaussianBlur(S * 0.035))
    out = Image.alpha_composite(out, Image.merge('RGBA', (*Image.new('RGB', (S, S), (90, 220, 255)).split(), st_glow.point(lambda v: int(v * 0.9)))))
    stargrad = gradient(128, (255, 255, 255), (200, 245, 255), (120, 210, 255)).resize((S, S))
    out = Image.alpha_composite(out, Image.merge('RGBA', (*stargrad.split(), st)))
    # small sparkles
    for (dx, dy, rr) in [(0.20, -0.20, 0.09), (-0.19, 0.17, 0.06)]:
        s2 = Image.new('L', (S, S), 0)
        ImageDraw.Draw(s2).polygon(star4(cx + S * dx, cy + S * dy, S * rr, 0.25), fill=255)
        out = Image.alpha_composite(out, Image.merge('RGBA', (*Image.new('RGB', (S, S), (255, 226, 140)).split(), s2)))
    # top gloss
    gloss = Image.new('L', (S, S), 0)
    ImageDraw.Draw(gloss).ellipse([-S * 0.3, -S * 0.75, S * 1.3, S * 0.42], fill=255)
    gloss = gloss.filter(ImageFilter.GaussianBlur(S * 0.02))
    out = Image.alpha_composite(out, Image.merge('RGBA', (*Image.new('RGB', (S, S), (255, 255, 255)).split(), gloss.point(lambda v: int(v * 0.07)))))
    return out.convert('RGB').resize((size, size), Image.LANCZOS)


def build(name, with_model):
    app = os.path.join(STAGE, name, "Payload", "TFTCoach.app")
    shutil.rmtree(os.path.dirname(os.path.dirname(app)), ignore_errors=True)
    os.makedirs(app)
    shutil.copy2(BIN, f"{app}/TFTCoach")
    # Font Open Sans (SIL OFL) cho giao diện
    font_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "assets", "fonts")
    fonts = []
    if os.path.isdir(font_dir):
        os.makedirs(f"{app}/Fonts", exist_ok=True)
        for fn in sorted(os.listdir(font_dir)):
            if fn.endswith(".ttf") or fn == "OFL.txt":
                shutil.copy2(os.path.join(font_dir, fn), f"{app}/Fonts/{fn}")
                if fn.endswith(".ttf"):
                    fonts.append(f"Fonts/{fn}")
    os.chmod(f"{app}/TFTCoach", 0o755)
    for fname, px in [("AppIcon60x60@2x.png", 120), ("AppIcon60x60@3x.png", 180), ("AppIcon76x76@2x~ipad.png", 152), ("AppIcon83.5x83.5@2x~ipad.png", 167)]:
        icon(px).save(f"{app}/{fname}")
    info = {
        "CFBundleDevelopmentRegion": "vi",
        "CFBundleDisplayName": "TFT Coach",
        "CFBundleName": "TFT Coach",
        "CFBundleExecutable": "TFTCoach",
        "CFBundleIdentifier": "com.iosvn.tftcoach",
        "CFBundleInfoDictionaryVersion": "6.0",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": "1.0." + os.environ.get("GITHUB_RUN_NUMBER", "0"),
        "CFBundleVersion": os.environ.get("GITHUB_RUN_NUMBER", "1"),
        "CFBundleSupportedPlatforms": ["iPhoneOS"],
        "DTPlatformName": "iphoneos",
        "DTSDKName": "iphoneos16.5",
        "DTPlatformVersion": "16.5",
        "MinimumOSVersion": "15.0",
        "UIDeviceFamily": [1, 2],
        "UIRequiredDeviceCapabilities": ["arm64", "metal"],
        "UILaunchScreen": {},
        "UIBackgroundModes": ["audio"],
        "UIApplicationSupportsIndirectInputEvents": True,
        "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"],
        "UISupportedInterfaceOrientations~ipad": ["UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown", "UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"],
        "UIFileSharingEnabled": True,
        "NSAppTransportSecurity": {"NSAllowsLocalNetworking": True, "NSAllowsArbitraryLoads": True},
        "NSLocalNetworkUsageDescription": "Kết nối tới máy chủ AI riêng của bạn trong mạng nội bộ (Ollama, LM Studio…).",
        "LSSupportsOpeningDocumentsInPlace": True,
        "CFBundleIcons": {"CFBundlePrimaryIcon": {"CFBundleIconFiles": ["AppIcon60x60"]}},
        "UIAppFonts": fonts,
        "CFBundleIcons~ipad": {"CFBundlePrimaryIcon": {"CFBundleIconFiles": ["AppIcon60x60", "AppIcon76x76", "AppIcon83.5x83.5"]}},
    }
    with open(f"{app}/Info.plist", "wb") as fh:
        plistlib.dump(info, fh, fmt=plistlib.FMT_BINARY)
    with open(f"{app}/PkgInfo", "w") as fh:
        fh.write("APPL????")
    # Extension Live đọc màn hình
    ext_bin = os.path.join(os.path.dirname(BIN), "TFTScreenReader")
    if os.path.exists(ext_bin):
        appex = f"{app}/PlugIns/TFTScreenReader.appex"
        os.makedirs(appex, exist_ok=True)
        shutil.copy2(ext_bin, f"{appex}/TFTScreenReader")
        os.chmod(f"{appex}/TFTScreenReader", 0o755)
        ext_info = {
            "CFBundleDevelopmentRegion": "vi",
            "CFBundleDisplayName": "TFT Coach Live",
            "CFBundleName": "TFTScreenReader",
            "CFBundleExecutable": "TFTScreenReader",
            "CFBundleIdentifier": info["CFBundleIdentifier"] + ".ScreenReader",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundlePackageType": "XPC!",
            "CFBundleShortVersionString": info["CFBundleShortVersionString"],
            "CFBundleVersion": info["CFBundleVersion"],
            "CFBundleSupportedPlatforms": ["iPhoneOS"],
            "DTPlatformName": "iphoneos",
            "DTSDKName": "iphoneos16.5",
            "DTPlatformVersion": "16.5",
            "MinimumOSVersion": "15.0",
            "UIDeviceFamily": [1, 2],
            "NSExtension": {
                "NSExtensionPointIdentifier": "com.apple.broadcast-services-upload",
                "NSExtensionPrincipalClass": "TFTSampleHandler",
                "RPBroadcastProcessMode": "RPBroadcastProcessModeSampleBuffer",
            },
        }
        with open(f"{appex}/Info.plist", "wb") as fh:
            plistlib.dump(ext_info, fh, fmt=plistlib.FMT_BINARY)
    else:
        print("Warning: TFTScreenReader not found, skipping Live extension")
    if with_model:
        shutil.copy2(MODEL, f"{app}/tft-qwen3-0.6b-q8_0.gguf")

    ipa = f"{OUT}/{name}.ipa"
    root = os.path.dirname(os.path.dirname(app))
    with zipfile.ZipFile(ipa, "w") as z:
        for dirpath, _, files in os.walk(root):
            for f in sorted(files):
                full = os.path.join(dirpath, f)
                arc = os.path.relpath(full, root)
                comp = zipfile.ZIP_STORED if f.endswith(".gguf") else zipfile.ZIP_DEFLATED
                z.write(full, arc, compress_type=comp)
    icon(1024).save(f"{OUT}/icon-preview.png")
    print(ipa, os.path.getsize(ipa))


if __name__ == "__main__":
    build("TFTCoach", False)
    if os.path.exists(MODEL):
        build("TFTCoach-Full", True)
    else:
        print(f"Skip TFTCoach-Full.ipa (model not found at {MODEL})")
