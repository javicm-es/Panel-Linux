set -eu
d="Panel Linux.app/Contents"
mkdir -p "$d/MacOS"
cat > "$d/Info.plist" <<'XML'
<plist version="1.0"><dict><key>CFBundleExecutable</key><string>Panel</string><key>CFBundleIdentifier</key><string>es.javicm.PanelLinux</string><key>CFBundleName</key><string>Panel Linux</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleVersion</key><string>15</string><key>CFBundleShortVersionString</key><string>1.5</string><key>CFBundleIconFile</key><string>Pollito.icns</string></dict></plist>
XML
mkdir -p "$d/Resources"
cp Pollito.icns "$d/Resources/"
swiftc -module-cache-path "$PWD/cache" -parse-as-library Panel.swift -o "$d/MacOS/Panel"
xattr -cr "Panel Linux.app"
codesign --force --sign - "Panel Linux.app"
