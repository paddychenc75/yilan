import Foundation
import Testing
@testable import Yilan

/// 视觉数值（v0.8 第二轮界面，技术方案第五部分第 4 节、7.1）。
/// 准备提交里只建空的套件，丙包写：强调色是默认蓝时 accentFill、accentTint、accentRing 和参数表差不超过 3；
/// radiusMenuItem == radiusMenu − menuInset。注意 Look.AccentMix 上的 TODO：照现在的比例在 sRGB 里混，对不齐 ±3。
/// TODO(丙)
@Suite("视觉数值（Look）")
struct LookTests {
}
