import Foundation
import Testing
@testable import Yilan

/// 视图里不写死颜色（v0.8 第二轮界面，技术方案第五部分第 4 节）。
/// 准备提交里只建空的套件，丙包写：扫 Views/ 下这一轮改过的文件，不能出现 `Color(red:`、`.opacity(0.` 这类写死的颜色
/// （白名单之外；Look.swift 本身不扫）。读源码照别的源码扫描测试，用 T5.sources()。
/// TODO(丙)
@Suite("视图里不写死颜色（Look）")
struct LookUsageTests {
}
