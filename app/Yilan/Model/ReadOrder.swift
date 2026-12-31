import Foundation

/// 后台读和写的先后（0.9.1 B1）：读之前领一个号，读完交回时比一比。
/// 期间一览写过这个文件，或者更晚开始的一次读取已经交回，这次读到的就是旧值，丢掉
struct ReadOrder {
    private var last = 0
    /// 每个文件现在的值是哪个号给的
    private var latest: [URL: Int] = [:]
    /// 换文件夹以前领的号都作废
    private var floor = 0

    /// 开始读：领号
    mutating func begin() -> Int {
        last += 1
        return last
    }

    /// 一览写完了这个文件
    mutating func wrote(_ url: URL) { latest[url] = begin() }

    /// 交回读到的值：能不能用
    mutating func accepts(_ url: URL, from read: Int) -> Bool {
        guard read > floor, read >= latest[url, default: 0] else { return false }
        latest[url] = read
        return true
    }

    mutating func reset() {
        latest = [:]
        floor = last
    }
}
