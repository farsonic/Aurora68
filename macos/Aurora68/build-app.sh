#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
# build-app.sh - make Aurora68.app, the native Mac application (README.md beside this file), on a Mac with macOS 12
# or later and the Command Line Tools (xcode-select --install). Nothing else is needed: the engine is C++ for Apple's
# clang, the application Swift for swiftc, and no Xcode project is involved.
#
#   macos/Aurora68/build-app.sh
#
# The result is build/aurora-native/Aurora68.app, signed ad hoc for this Mac. Nothing of Apple's goes in: the ROM and
# the disc and disk images are the user's, chosen in the application's settings.
set -e
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
out="$root/build/aurora-native"
app="$out/Aurora68.app"
arch="$(uname -m)"
mkdir -p "$out"

xcrun --find clang++ >/dev/null 2>&1 || { echo "clang++ not found: install the Command Line Tools (xcode-select --install)"; exit 1; }
xcrun --find swiftc >/dev/null 2>&1 || { echo "swiftc not found: install the Command Line Tools (xcode-select --install)"; exit 1; }

# The engine: the PowerPC machine (emu68/src/ppcsys) and its host, as a static library, and aurora-cli beside it
echo "compiling the engine ($(xcrun clang++ --version 2>&1 | head -1))"
make -s -C "$here/engine" -j"$(sysctl -n hw.ncpu)" BUILD="$out/engine" \
     CXX="xcrun clang++ -arch $arch -mmacosx-version-min=12.0"

# The application. The program is compiled first and the bundle made only when that worked.
bin="$out/Aurora68.bin"
log="$out/swiftc.log"
echo "compiling the application ($(xcrun swiftc --version 2>&1 | head -1))"
if ! xcrun --sdk macosx swiftc -O -parse-as-library -target "$arch-apple-macos12.0" \
        -import-objc-header "$here/engine/aurora_engine.h" \
        -framework SwiftUI -framework AppKit -o "$bin" "$here/App/Aurora68App.swift" \
        "$out/engine/libaurora.a" -lc++ > "$log" 2>&1; then
    echo
    echo "the compile failed; the first errors (all of it in $log):"
    grep -m 8 -E "error:|cannot|not supported|compiled with" "$log" || head -20 "$log"
    if grep -q "redefinition of module 'SwiftBridging'" "$log"; then
        echo
        echo "A known fault of the Command Line Tools 16 when they were installed over older ones: an old"
        echo "usr/include/swift/module.modulemap is left beside the new bridging.modulemap, and both define SwiftBridging."
        echo "Move the old one aside (it can be put back) and build again:"
        echo "  sudo mv /Library/Developer/CommandLineTools/usr/include/swift/module.modulemap \\"
        echo "          /Library/Developer/CommandLineTools/usr/include/swift/module.modulemap.old"
    elif grep -q -E "this SDK is not supported by the compiler|compiled with Swift|failed to build module|swiftinterface" "$log"; then
        echo
        echo "This is the usual sign of a Swift compiler that does not match the macOS SDK beside it (the Command Line"
        echo "Tools after a macOS update, or Xcode and the Command Line Tools at different versions):"
        echo "  compiler: $(xcrun swiftc --version 2>&1 | head -1)"
        echo "  SDK:      $(xcrun --sdk macosx --show-sdk-version 2>&1) at $(xcrun --sdk macosx --show-sdk-path 2>&1)"
        echo "Reinstalling the Command Line Tools usually mends it (move /Library/Developer/CommandLineTools aside with"
        echo "sudo mv, then xcode-select --install), or select Xcode's own: sudo xcode-select -s /Applications/Xcode.app"
    fi
    exit 1
fi
grep -E "warning:" "$log" | head -5 || true

# The bundle. An earlier one is moved aside, not deleted.
if [ -d "$app" ]; then
    mv "$app" "$out/Aurora68.app.old-$(date +%s)"
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
mv "$bin" "$app/Contents/MacOS/Aurora68"
cp "$out/engine/aurora-cli" "$app/Contents/MacOS/aurora-cli"
version="$(git -C "$root" describe --tags --always 2>/dev/null || echo dev)"
cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Aurora68</string>
    <key>CFBundleDisplayName</key><string>Aurora68</string>
    <key>CFBundleExecutable</key><string>Aurora68</string>
    <key>CFBundleIdentifier</key><string>org.aurora68.native</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>LSMinimumSystemVersion</key><string>12.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSHumanReadableCopyright</key><string>MPL-2.0. The ROM and the system software are the user's own.</string>
</dict>
</plist>
EOF
printf 'APPL????' > "$app/Contents/PkgInfo"

# Signed ad hoc without the hardened runtime, so the PowerPC translator may map MAP_JIT memory without an entitlement
codesign --force --sign - "$app/Contents/MacOS/aurora-cli" >/dev/null 2>&1 || true
codesign --force --sign - "$app" >/dev/null 2>&1 || echo "(codesign failed: the application may need right-click > Open the first time)"

echo
echo "made $app"
echo "  open \"$app\""
echo "without a window: \"$app/Contents/MacOS/aurora-cli\" ROM --cd IMAGE --seconds 60 --shot shot.ppm"
