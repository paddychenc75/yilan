import AppKit

/// 一览拷贝东西用的剪贴板：平时是系统剪贴板；跑自动测试时换成单独的一个，不覆盖使用者刚拷贝的内容
enum AppPasteboard {
    static var shared: NSPasteboard {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil
            ? .general : NSPasteboard(name: NSPasteboard.Name("yilan-test-general"))
    }
}
