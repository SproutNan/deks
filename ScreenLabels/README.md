# 屏幕标签

独立的 macOS 小工具。每台显示器有一个标签，切换桌面或进入全屏后仍显示同一个名字。标签按显示器 UUID 保存在本机。应用无需辅助功能或录屏权限，也不会管理其他窗口、接管手势或占用程序坞。

- 单击标签即可改名。点「保存」或按回车确认，点「取消」或按 Esc 还原。空白名称会保留旧值。
- 新显示器的标签默认位于顶部菜单栏下方。右键可移到底部，各屏位置独立保存。
- 右键任一标签可设置「登录时启动」或退出。登录启动默认关闭。

## 本机构建

在装有 Swift 6 工具链的 Mac 上进入本目录，运行以下命令。生成的应用支持 macOS 13 及以上版本，无需安装 Deks。

```sh
./build.sh
open .build/屏幕标签.app
```

将应用复制到「应用程序」后再启用登录启动。显示器重新接入时，macOS 若分配了新的 UUID，点按标签即可重新命名。

## 检查

```sh
mkdir -p .build
xcrun swiftc -swift-version 6 -parse-as-library Check.swift DisplayLabel.swift -o .build/Check
.build/Check
```
