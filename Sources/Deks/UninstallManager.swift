import AppKit
import Foundation

@MainActor
enum UninstallManager {
    static func confirmAndUninstall() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "删除 Deks？"
        alert.informativeText =
            "将从「应用程序」中移除 Deks，清除本地数据，并重置 Deks 的辅助功能权限。"
        alert.addButton(withTitle: "删除 Deks")
        alert.addButton(withTitle: "取消")

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else { return }

        performUninstall()
    }

    private static func performUninstall() {
        let script =
            #"sleep 1; pkill -x Deks >/dev/null 2>&1 || true; tccutil reset Accessibility com.neelbansal.deks || true; rm -rf \"/Applications/Deks.app\"; rm -rf \"$HOME/Library/Application Support/Deks\""#
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/zsh")
        process.arguments = ["-lc", script]
        try? process.run()

        NSApp.terminate(nil)
    }
}
