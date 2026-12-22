#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
{ echo 'import AppKit'; sed -n '/^extension WorkspaceColor {/,/^}/p' Sources/Deks/MenuBarManager.swift; } > "$dir/Color.swift"
swiftc -O scripts/Launcher.swift -o "$dir/helper"
swiftc scripts/DockSmoke.swift Sources/Deks/{DockLauncher,Models,Persistence}.swift "$dir/Color.swift" -o "$dir/test"
id=$("$dir/test" "$dir")
mkdir -p "$dir/Probe.app/Contents/MacOS"
cat > "$dir/probe.swift" <<'SWIFT'
import AppKit
class Probe: NSObject, NSApplicationDelegate {
    func application(_ app: NSApplication, open urls: [URL]) {
        try! urls[0].absoluteString.write(to: Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("result"), atomically: true, encoding: .utf8)
        exit(0)
    }
}
let app = NSApplication.shared
let probe = Probe()
app.delegate = probe
DispatchQueue.main.asyncAfter(deadline: .now()+8) { exit(1) }
app.run()
SWIFT
swiftc "$dir/probe.swift" -o "$dir/Probe.app/Contents/MacOS/Probe"
echo '{ CFBundleExecutable = Probe; CFBundleIdentifier = "local.deks.testprobe"; CFBundlePackageType = APPL; LSUIElement = 1; }' > "$dir/Probe.app/Contents/Info.plist"
plutil -convert xml1 "$dir/Probe.app/Contents/Info.plist"
codesign -s - "$dir/Probe.app"
open -g "$dir/$id/实验-测试.app"
for i in {1..100}; do [ -f "$dir/result" ] && break; sleep 0.1; done
test "$(cat "$dir/result")" = "deks-workspace://switch/$id"
echo "Dock launcher smoke test passed"
