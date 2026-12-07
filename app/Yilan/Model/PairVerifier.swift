import Foundation

/// 验明一对（v0.7 PR1、PR2、PR13，技术方案第四部分 3.3）：比两个文件的拍摄信息，纯函数。
/// 后台验明（pairsDidLoad、补验）和以后的当场验明（C7）用同一个判断。
///
/// RAW + JPEG：型号、厂商规整（去首尾空白和结尾的 NUL、转小写）后比，拍摄时间比到秒（不比亚秒、不比时区偏移）。
/// 按 `.relaxedRAW`（prd 1.9 第 2 条）：只有「两边都读得出但对不上」「JPEG / HEIF 一边读不出」「RAW 打不开」才不合；
/// RAW 一边读不出的那一项不比。实况照片：两个文件里的实况标记都有并且相同，不看时间和相机。
enum PairVerifier {
    enum Leniency: Sendable { case strict, relaxedRAW }
    /// 已定（prd 1.9 第 2 条）：.relaxedRAW。.strict（1.8 第 20 条字面）只留给测试对照
    static let leniency: Leniency = .relaxedRAW

    /// 一对的两个文件是不是同一张。shownSize、otherSize：扫描时的文件大小，0 字节直接算打不开（不用看记录）
    static func verdict(_ group: ItemGroup, shown: CaptureRecord, other: CaptureRecord,
                        leniency: Leniency = PairVerifier.leniency) -> Bool {
        guard group.shown.fileSize > 0, group.other.fileSize > 0 else { return false }
        return verdict(shown: shown, other: other, kind: group.kind, leniency: leniency)
    }

    /// shown：JPEG / HEIF（实况照片的照片）；other：RAW（实况照片的 .MOV）
    static func verdict(shown: CaptureRecord, other: CaptureRecord, kind: GroupKind,
                        leniency: Leniency = PairVerifier.leniency) -> Bool {
        switch kind {
        case .livePhoto:
            guard let a = shown.livePhotoID, let b = other.livePhotoID, !a.isEmpty else { return false }
            return a == b
        case .rawPlusJPEG:
            return rawPlusJPEG(jpeg: shown, raw: other, leniency: leniency)
        }
    }

    private static func rawPlusJPEG(jpeg: CaptureRecord, raw: CaptureRecord, leniency: Leniency) -> Bool {
        // RAW 打不开（损坏、没有权限、慢盘上读超时）：B 的记录是空的，连宽高都没有（PR-08、PR-285）
        guard raw.displayWidth != nil || raw.displayHeight != nil else { return false }
        // JPEG / HEIF 一边读不出相机或拍摄时间：不合，不放宽（PR-07、PR-08）
        guard let jpegModel = normalized(jpeg.model), let jpegMake = normalized(jpeg.make),
              let jpegTime = jpeg.wallClock else { return false }
        let strict = leniency == .strict
        // 每一项分开比：RAW 读得出就必须相同；RAW 读不出时 .relaxedRAW 不比这一项（PR-06）
        if let rawModel = normalized(raw.model) {
            guard rawModel == jpegModel else { return false }
        } else if strict { return false }
        if let rawMake = normalized(raw.make) {
            guard rawMake == jpegMake else { return false }
        } else if strict { return false }
        if let rawTime = raw.wallClock {
            guard floor(rawTime) == floor(jpegTime) else { return false }
        } else if strict { return false }
        return true
    }

    /// 型号、厂商的规整：去首尾空白和结尾的 NUL、转小写（实验 2 结论 4：OM、宾得、理光的 RAW 尾部补空格）。空的算读不出
    static func normalized(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\0")))
        return trimmed.isEmpty ? nil : trimmed.lowercased()
    }
}
