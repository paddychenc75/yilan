import Foundation
import Testing
@testable import Yilan

/// 路径菜单的内容（v0.8 FT18，技术方案第五部分 7.1，规格 GO-78 至 GO-82、GO-88）。
/// 准备提交里只建空的套件，甲包写：上层依次列到盘根、外接盘到卷根为止、盘根时上层为空、
/// 批量中上层各项是灰的、改键后菜单里的键跟着变、不调用 FileManager（注入的假对象）。
/// TODO(甲)
@Suite("路径菜单的内容（FT18）")
struct PathMenuContentTests {
}
