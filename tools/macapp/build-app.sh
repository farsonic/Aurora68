#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
# build-app.sh - make "Aurora68 Emulator.app" on a Mac (macOS 12 or later, the Command Line Tools: xcode-select --install).
#
#   tools/macapp/build-app.sh [KERNEL] [DECLROM]
#
# KERNEL (default: build/psmac/Emu68.img.gz, then psmac-build/Emu68.img.gz, then a release's kernel8.img in dist/)
# and DECLROM (default: mac/build/psmac.declrom) go into the application as its defaults; both can be changed in
# its settings. Nothing of Apple's or the Raspberry Pi Foundation's goes in: the ROMs and disk images are the
# user's, and the Pi 3 device tree is fetched on first start (get-firmware.sh's address, checked by its checksum).
# The result is build/macapp/Aurora68 Emulator.app, signed ad hoc for this Mac.
set -e
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
out="$root/build/macapp"
app="$out/Aurora68 Emulator.app"

kernel="$1"
if [ -z "$kernel" ]; then
    for k in "$root/build/psmac/Emu68.img.gz" "$root/psmac-build/Emu68.img.gz" "$root/build/psmac/Emu68.img"; do
        if [ -f "$k" ]; then kernel="$k"; break; fi
    done
fi
declrom="${2:-$root/mac/build/psmac.declrom}"

xcrun --find swiftc >/dev/null 2>&1 || { echo "swiftc not found: install the Command Line Tools (xcode-select --install)"; exit 1; }

# The program is compiled first, and the bundle made only when that worked: a failed compile used to leave an
# application without its executable ("The application cannot be opened because its executable is missing").
mkdir -p "$out"
bin="$out/Aurora68Emulator.bin"
log="$out/swiftc.log"
echo "compiling the application ($(xcrun swiftc --version 2>&1 | head -1))"
if ! xcrun --sdk macosx swiftc -O -parse-as-library -target "$(uname -m)-apple-macos12.0" \
        -framework SwiftUI -framework AppKit -o "$bin" "$here/Aurora68Emulator.swift" > "$log" 2>&1; then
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
        exit 1
    fi
    if grep -q -E "this SDK is not supported by the compiler|compiled with Swift|failed to build module|swiftinterface" "$log"; then
        echo
        echo "This is the usual sign of a Swift compiler that does not match the macOS SDK beside it (the Command Line"
        echo "Tools after a macOS update, or Xcode and the Command Line Tools at different versions):"
        echo "  compiler: $(xcrun swiftc --version 2>&1 | head -1)"
        echo "  SDK:      $(xcrun --sdk macosx --show-sdk-version 2>&1) at $(xcrun --sdk macosx --show-sdk-path 2>&1)"
        echo "  selected: $(xcode-select -p 2>&1)"
        echo "Update the Command Line Tools (System Settings, General, Software Update; or softwareupdate --list), or"
        echo "if Xcode is installed use it instead: sudo xcode-select -s /Applications/Xcode.app/Contents/Developer"
    fi
    exit 1
fi

if [ -e "$app" ]; then
    mv "$app" "$out/Aurora68 Emulator.old.$$.app"      # moved aside, not deleted
fi
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

version=$(sed -n 's/^## \([0-9][0-9.]*\).*/\1/p' "$root/RELEASE-NOTES.md" | head -1)
version=${version:-0}
cat > "$app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Aurora68 Emulator</string>
    <key>CFBundleDisplayName</key><string>Aurora68 Emulator</string>
    <key>CFBundleIdentifier</key><string>org.aurora68.emulator</string>
    <key>CFBundleExecutable</key><string>Aurora68Emulator</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>LSMinimumSystemVersion</key><string>12.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
EOF

mv "$bin" "$app/Contents/MacOS/Aurora68Emulator"

cp "$here/aurora68-qemu.py" "$root/tools/pinet.py" "$root/tools/get-firmware.sh" "$app/Contents/Resources/"
if [ -n "$kernel" ] && [ -f "$kernel" ]; then
    cp "$kernel" "$app/Contents/Resources/kernel8.img"
    echo "kernel: $kernel"
else
    echo "no kernel built: choose one under Advanced (a release's kernel8.img, or build/psmac/Emu68.img.gz)"
fi
if [ -f "$declrom" ]; then
    cp "$declrom" "$app/Contents/Resources/aurora68.declrom"
    echo "declaration ROM: $declrom"
else
    echo "no declaration ROM (make -C mac): choose one in the 68k settings"
fi

codesign --force --deep -s - "$app" 2>/dev/null || echo "(not signed: codesign failed; the app still runs from this Mac)"
command -v qemu-system-aarch64 >/dev/null || [ -x /opt/homebrew/bin/qemu-system-aarch64 ] || \
    echo "note: QEMU is not installed yet: brew install qemu"
echo "made: $app"
