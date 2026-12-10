import os, plistlib, shutil, sys, zipfile
from PIL import Image, ImageDraw, ImageFont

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


def icon(size):
    s = 1024
    im = Image.new("RGB", (s, s), (18, 28, 52))
    d = ImageDraw.Draw(im)
    for y in range(s):  # vertical gradient
        t = y / s
        d.line([(0, y), (s, y)], fill=(int(18 + 30 * t), int(28 + 20 * t), int(52 + 60 * t)))
    import math
    cx, cy, r = s / 2, s / 2 - 40, 330
    hexpts = [(cx + r * math.cos(math.radians(60 * i - 90)), cy + r * math.sin(math.radians(60 * i - 90))) for i in range(6)]
    d.polygon(hexpts, fill=(232, 182, 72))
    r2 = r - 46
    hex2 = [(cx + r2 * math.cos(math.radians(60 * i - 90)), cy + r2 * math.sin(math.radians(60 * i - 90))) for i in range(6)]
    d.polygon(hex2, fill=(24, 36, 70))
    f = load_font(230)
    d.text((cx, cy + 8), "AI", font=f, fill=(232, 182, 72), anchor="mm")
    f2 = load_font(120)
    d.text((cx, s - 150), "COACH", font=f2, fill=(240, 240, 245), anchor="mm")
    return im.resize((size, size), Image.LANCZOS)


def build(name, with_model):
    app = os.path.join(STAGE, name, "Payload", "TFTCoach.app")
    shutil.rmtree(os.path.dirname(os.path.dirname(app)), ignore_errors=True)
    os.makedirs(app)
    shutil.copy2(BIN, f"{app}/TFTCoach")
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
        "LSSupportsOpeningDocumentsInPlace": True,
        "CFBundleIcons": {"CFBundlePrimaryIcon": {"CFBundleIconFiles": ["AppIcon60x60"]}},
        "CFBundleIcons~ipad": {"CFBundlePrimaryIcon": {"CFBundleIconFiles": ["AppIcon60x60", "AppIcon76x76", "AppIcon83.5x83.5"]}},
    }
    with open(f"{app}/Info.plist", "wb") as fh:
        plistlib.dump(info, fh, fmt=plistlib.FMT_BINARY)
    with open(f"{app}/PkgInfo", "w") as fh:
        fh.write("APPL????")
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
    build("TFTCoach-Lite", False)
    if os.path.exists(MODEL):
        build("TFTCoach-Full", True)
    else:
        print(f"Skip TFTCoach-Full.ipa (model not found at {MODEL})")
