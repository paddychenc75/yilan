import AppKit
import DiskArbitration
import Foundation
import IOKit
import NetFS

// v0.8 文件夹边栏、换文件夹、整理（技术方案第二部分做法 A5、A6、A13）。
// 边栏、换文件夹、整理对话框里所有碰盘的调用只写在这个文件里，只在 DiskQueues 上执行，主线程一次都不碰。

// MARK: - 出错的分类

/// 读盘、建文件夹出错时，给用户看的是哪一类（SB-97、SB-110、SB-62）
enum FolderIOProblem: Equatable, Sendable {
    /// 没有权限：被授权框拒绝（EPERM）、Unix 权限（EACCES）
    case denied
    /// 连不上：网络盘断线、超时、服务器不在了
    case unreachable
    /// 找不到：路径不在了，或者路径上有一段不是文件夹
    case missing
    /// 其他：写系统给的原因
    case other(String)
}

/// 建文件夹失败（FolderIO.createFolder）
enum FolderIOError: Error, Equatable, Sendable {
    /// 同名的已经在了（mkdir 返回 EEXIST）：不覆盖、不合并（NF-50）。isDirectory：占着这个名字的是不是文件夹（FV-64 要分开）
    case alreadyExists(isDirectory: Bool)
    /// 其他原因，按 FolderIO.problem 分好类
    case failed(FolderIOProblem)
}

// MARK: - 一览自己建的文件夹

/// 一览这一步自己建的文件夹（技术方案第零部分 1.2）。构造函数 fileprivate：只有 FolderIO.createFolder 造得出来，
/// 所以 FolderIO.removeIfEmpty 不会被拿去删用户原有的文件夹
struct CreatedFolder: Equatable, Sendable {
    let url: URL
    /// 建好时的文件编号（st_ino）
    let fileID: UInt64
    /// 建好时所在的卷（st_dev）。卷被拔掉再插上编号会变，那时当成“已经不是当初那个”，留着不删（安全的一边）
    let volumeID: String

    let creationDate: Date?
    let modificationDate: Date?
    let addedDate: Date?

    fileprivate init(url: URL, attributes: stat) {
        self.url = url
        self.fileID = UInt64(attributes.st_ino)
        self.volumeID = String(attributes.st_dev)
        // 新目录尚未出现在下次扫描里。仍在创建队列上取本项日期，文件身份以 mkdir 后的 lstat 为准。
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey, .addedToDirectoryDateKey])
        creationDate = values?.creationDate
        modificationDate = values?.contentModificationDate
        addedDate = values?.directoryAddedDate
    }
}

extension URLResourceValues {
    /// APFS 缺失添加时间时，列目录预取可能得到 Unix 0，单项查询则为空。仅添加时间做此处理。
    var directoryAddedDate: Date? {
        guard let date = addedToDirectoryDate, date.timeIntervalSince1970 != 0 else { return nil }
        return date
    }
}

/// FolderIO.removeIfEmpty 的结果
enum RemoveEmptyOutcome: Equatable, Sendable {
    /// 删掉了
    case removed
    /// 里面还有别的东西，留着
    case keptNotEmpty
    /// 这个路径上现在的已经不是当初建的那个文件夹（被删、被换、被移走），留着不碰
    case keptReplaced
    /// 删的时候出错，写系统的原因；文件夹留着
    case failed(String)
}

// MARK: - 列子文件夹、探测位置

/// 边栏、上一个 / 下一个文件夹列出的一个子文件夹
struct Subfolder: Equatable, Sendable {
    let url: URL
    var name: String { url.lastPathComponent }
    /// 文件编号：当前文件夹在访达里被改名时，靠它在上一级里认出来（SB-127）
    let fileID: UInt64?
    /// 仅来自列目录时该目录项自己的属性；不遍历目录内的文件。
    var creationDate: Date? = nil
    var modificationDate: Date? = nil
    var addedDate: Date? = nil
}

/// 列一层子文件夹的结果
enum ListOutcome: Equatable, Sendable {
    /// 已按显示的名字排好（FolderDisplayName.sorted 的规则，SB-13、SB-221）
    case listed([Subfolder])
    case failed(FolderIOProblem)
}

/// 一个同级文件夹里有没有一览能打开的文件（GO-14 至 GO-16、GO-25）
enum MediaProbe: Equatable, Sendable {
    case yes
    case no
    /// 没有权限读：跳过（GO-25）
    case denied
    /// 读不了（断线等）：跳过
    case unreachable
}

/// 新建文件夹对话框打开时对“建在哪”的探测（NF-07、NF-12、NF-18、NF-19）。只看不写
struct LocationProbe: Equatable, Sendable {
    var exists = false
    var isDirectory = false
    /// 访达替身（不含符号链接：isAliasFileKey 对符号链接也是 true，先看 isSymbolicLink，实验 X21）
    var isAlias = false
    var isSymbolicLink = false
    /// 卷是只读的（只读的盘、写保护的存储卡、只读的磁盘映像，NF-18）
    var volumeReadOnly = false
    /// 这里能不能写：只靠 access(W_OK)（实验 X20：只读卷、权限、ACL、锁定、系统保护都认得出）
    var writable = false
    /// 卷区分大小写（NF-12、NF-49）
    var caseSensitive = false
    /// 卷名（“建在…”一行，NF-07）
    var volumeName: String?
    /// 这里已有的子文件夹名、文件名（替身、符号链接都算文件），重名检查用（NF-12、NF-13）
    var childFolders: Set<String> = []
    var childFiles: Set<String> = []
    /// 读不了这一层时的原因（读不了时 childFolders、childFiles 是空的）
    var problem: FolderIOProblem?

    var childNames: Set<String> { childFolders.union(childFiles) }
}

// MARK: - 挂载表（getfsstat、DiskArbitration）

/// getfsstat 的一项（只取挂载表里的字段，不向文件系统要新数据）
struct MountRecord: Equatable, Sendable {
    var mountPoint: String
    /// f_fstypename：apfs、hfs、exfat、msdos、smbfs、afpfs、nfs、webdav……
    var fsType: String
    /// f_mntfromname：本机盘是 /dev/diskNsM，网络盘是 //user@server/share
    var mountedFrom: String
    /// f_flags：MNT_DONTBROWSE、MNT_RDONLY、MNT_LOCAL、MNT_ROOTFS……
    var flags: UInt32

    func has(_ flag: Int32) -> Bool { flags & UInt32(bitPattern: flag) != 0 }
}

/// DiskArbitration 对本机盘的描述，和 IOKit 上 APFS 卷的 Role（实验 X9）
struct DiskRecord: Equatable, Sendable {
    var volumeName: String?
    var mediaRemovable: Bool?
    var mediaEjectable: Bool?
    var deviceInternal: Bool?
    var deviceProtocol: String?
    var deviceModel: String?
    var volumeUUID: String?
    /// APFS 卷的角色（["Backup"]、["Recovery"]……）；没有就是空
    var roles: [String] = []
}

/// 列一次挂载表的结果：“位置”组的卷（已排好）和启动盘
struct VolumeSnapshot: Equatable, Sendable {
    var volumes: [VolumeInfo] = []
    var boot: VolumeInfo?
}

/// 重新连接网络盘的结果（FT24）
enum MountOutcome: Equatable, Sendable {
    /// 连上了：挂载点
    case mounted(String)
    /// 没连上（取消、连不上、超时）：系统给的错误码
    case failed(Int32)
}

// MARK: - FolderIO

enum FolderIO {
    /// 测试替身（写法同 BatchTransfer.Disk）：碰盘的几步换成会在某一步出事的版本
    struct Disk: Sendable {
        /// 列一层子文件夹
        var listSubfolders: @Sendable (URL) -> ListOutcome = { FolderIO.listSubfoldersLive($0) }
        /// 列出文件夹里的全部名字（含“.”开头的、`._` 开头的）
        var listAll: @Sendable (String) throws -> [String] = { try FolderIO.allNames(in: $0) }
        /// 删一个文件：成功返回 0，失败返回 errno
        var unlinkFile: @Sendable (String) -> Int32 = { Darwin.unlink($0) == 0 ? 0 : errno }
        /// 删一个空文件夹：成功返回 0，失败返回 errno（非空时系统返回 ENOTEMPTY）
        var removeDirectory: @Sendable (String) -> Int32 = { Darwin.rmdir($0) == 0 ? 0 : errno }

        static let live = Disk()
    }

    // MARK: 出错的分类

    /// 把系统错误分成“没有权限 / 连不上 / 找不到 / 其他”（技术方案 A5，实验 X7）。
    /// 错误可能包在 NSCocoaErrorDomain 里（NSUnderlyingErrorKey），也可能是 NSOSStatusErrorDomain 的 -43：不能只看 POSIX 错误码。
    /// onNetworkVolume：EIO 在网络盘上算“连不上”，本机盘上算“其他”
    static func problem(for error: Error, onNetworkVolume: Bool = false) -> FolderIOProblem {
        let reason = (error as NSError).localizedDescription
        // 由外往里一层层看，取第一个认得的；最里面那层通常是 POSIX 错误码
        var chain: [NSError] = []
        var next: NSError? = error as NSError
        while let e = next, chain.count < 8 {
            chain.append(e)
            next = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        // POSIX 错误码最准，先找它
        for e in chain where e.domain == NSPOSIXErrorDomain {
            if let p = problem(posix: Int32(e.code), onNetworkVolume: onNetworkVolume) { return p }
        }
        for e in chain {
            switch e.domain {
            case NSCocoaErrorDomain:
                switch e.code {
                case NSFileNoSuchFileError, NSFileReadNoSuchFileError: return .missing
                case NSFileReadNoPermissionError, NSFileWriteNoPermissionError: return .denied
                default: break
                }
            case NSOSStatusErrorDomain:
                switch e.code {
                case -43, -35, -120: return .missing         // fnfErr、nsvErr（卷不在）、dirNFErr
                case -54, -5000, -61: return .denied         // permErr、afpAccessDenied、wrPermErr
                default: break
                }
            case NSURLErrorDomain:
                switch e.code {
                case NSURLErrorTimedOut, NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost,
                     NSURLErrorNotConnectedToInternet, NSURLErrorCannotFindHost:
                    return .unreachable
                default: break
                }
            default: break
            }
        }
        return .other(reason)
    }

    /// 只按 POSIX 错误码分类；认不出的返回 nil
    static func problem(posix code: Int32, onNetworkVolume: Bool = false) -> FolderIOProblem? {
        switch code {
        case EPERM, EACCES: return .denied
        case ETIMEDOUT, ENOTCONN, EHOSTDOWN, EHOSTUNREACH, ENETDOWN, ENETUNREACH, ENETRESET, ECONNRESET, ECONNABORTED,
             ECONNREFUSED, ESTALE, ENXIO:
            return .unreachable
        case EIO: return onNetworkVolume ? .unreachable : nil
        case ENOENT, ENOTDIR: return .missing
        default: return nil
        }
    }

    /// 一个 errno 对应的错误（给 problem(for:) 和系统原因的文字用）
    static func posixError(_ code: Int32) -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(code))
    }

    // MARK: 排序

    /// 同一层子文件夹的顺序（SB-13、GO-12）：数字按大小、不分大小写，和访达一致；边栏和“下一个文件夹”共用这一处。
    /// 不用 FolderScanner.naturalLess：它先比去掉扩展名的部分，“2026.01”这类名字会被当成带扩展名
    static func nameLess(_ a: String, _ b: String) -> Bool {
        let r = a.localizedStandardCompare(b)
        if r == .orderedSame { return a < b }   // 保证排序稳定
        return r == .orderedAscending
    }

    static func sortedNames(_ names: [String]) -> [String] { names.sorted(by: nameLess) }

    // MARK: 列子文件夹

    /// 列一层子文件夹（SB-102 至 SB-105）：“.”开头的、系统标了隐藏的、包、符号链接、访达替身都不要。在 DiskQueues 上调
    static func listSubfolders(_ url: URL, disk: Disk = .live) -> ListOutcome { disk.listSubfolders(url) }

    /// 只探测可见子行的下一层。遇到第一个可列目录即停，普通文件连资源属性也不读。
    /// 超预算、权限不足和设备断开都返回未知，保留用户主动展开或重试的入口。
    static func containsSubfolder(_ url: URL, limit: Int = 4096) -> Bool? {
        let fd = open(url.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        guard let directory = fdopendir(fd) else { close(fd); return nil }
        defer { closedir(directory) }
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isHiddenKey, .isSymbolicLinkKey, .isAliasFileKey]
        var remaining = limit
        while true {
            errno = 0
            guard let entry = readdir(directory) else { return errno == 0 ? false : nil }
            // . 和 .. 不计入预算。隐藏文件也必须计数，不能因不可见而无限遍历。
            let hidden = entry.pointee.d_name.0 == 46
            if hidden && (entry.pointee.d_namlen == 1 || (entry.pointee.d_namlen == 2 && entry.pointee.d_name.1 == 46)) { continue }
            guard remaining > 0 else { return nil }
            remaining -= 1
            if hidden { continue }
            let type = Int32(entry.pointee.d_type)
            guard type == DT_DIR || type == DT_UNKNOWN else { continue }
            let name = withUnsafePointer(to: &entry.pointee.d_name) {
                String(validatingCString: UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self))
            }
            guard let name else { return nil }
            let child = url.appendingPathComponent(name, isDirectory: true)
            guard let values = try? child.resourceValues(forKeys: keys), values.isDirectory != nil else { return nil }
            if isListableSubfolder(name: name, values: values) { return true }
        }
    }

    static func listSubfoldersLive(_ url: URL) -> ListOutcome {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isHiddenKey, .isSymbolicLinkKey, .isAliasFileKey,
                                         .fileIdentifierKey, .creationDateKey, .contentModificationDateKey, .addedToDirectoryDateKey]
        do {
            let urls = try FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants])
            var folders: [Subfolder] = []
            for child in urls {
                guard let v = try? child.resourceValues(forKeys: keys) else { continue }
                if let folder = subfolder(child, v) { folders.append(folder) }
            }
            return .listed(sortSubfolders(folders))
        } catch {
            return .failed(problem(for: error, onNetworkVolume: isOnNetworkVolume(url.path)))
        }
    }

    /// 子文件夹按显示的名字排（SB-13、SB-221、GO-12、GF-06：和访达、边栏一样）。纯计算，不碰盘（FolderDisplayName 只看路径文字）。
    /// 每个文件夹的路径和显示的名字只算一次再排：原来在比较里算 standardizedFileURL，2,000 个要比两万多次，
    /// 列一层慢到 1 秒以上（SB-177 的测试 2026-12-15 抓到）
    static func sortSubfolders(_ folders: [Subfolder], home: String = NSHomeDirectory()) -> [Subfolder] {
        folders
            .map { folder -> (folder: Subfolder, shown: String, name: String) in
                let path = folder.url.standardizedFileURL.path
                return (folder, FolderDisplayName.name(ofPath: path, home: home), (path as NSString).lastPathComponent)
            }
            .sorted { a, b in
                let r = a.shown.localizedStandardCompare(b.shown)
                if r != .orderedSame { return r == .orderedAscending }
                return nameLess(a.name, b.name)
            }
            .map(\.folder)
    }

    /// 一项算不算要列的子文件夹（SB-102 至 SB-105、GF-02）：“.”开头的、系统标了隐藏的、包、符号链接、访达替身都不要。
    /// 只看列目录时已经取到的属性，不碰盘（v0.8 第六部分 3.1：打开文件夹的那一次列目录顺带拿子文件夹）
    static func isListableSubfolder(name: String, values v: URLResourceValues) -> Bool {
        v.isDirectory == true && v.isPackage != true && v.isHidden != true && v.isSymbolicLink != true && v.isAliasFile != true
            && !name.hasPrefix(".")
    }

    /// 一项是不是要列出来的子文件夹。指向文件夹的符号链接 isDirectory 读的是链接本身（false），再加 isSymbolicLink 保险；
    /// 替身是文件（实验 X21）
    static func subfolder(_ url: URL, _ v: URLResourceValues) -> Subfolder? {
        guard isListableSubfolder(name: url.lastPathComponent, values: v) else { return nil }
        return Subfolder(url: url, fileID: v.fileIdentifier, creationDate: v.creationDate,
                         modificationDate: v.contentModificationDate, addedDate: v.directoryAddedDate)
    }

    // MARK: 探测位置

    /// 路径的最后一级是符号链接时换成它指向的地方（realpath）；不是链接、链接断了时原样返回（v0.8 RV-10）。
    /// 当前文件夹、要建在的地方用它；目标和里面的项照旧不跟随链接（FV-56 ②）。碰盘，在 DiskQueues 上调
    static func followingLastLink(_ url: URL) -> URL {
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFLNK, let real = realpath(url.path, nil) else { return url }
        defer { free(real) }
        return URL(fileURLWithPath: String(cString: real), isDirectory: true)
    }

    /// 新建文件夹对话框打开时探测“建在哪”（NF-07、NF-12、NF-13、NF-18、NF-19）。只看不写，在 DiskQueues 上调。
    /// followLink：最后一级是符号链接时看它指向的文件夹（当前文件夹就是链接时照样能查重名和权限，v0.8 RV-10）
    static func probeLocation(_ url: URL, followLink: Bool = false) -> LocationProbe {
        let url = followLink ? followingLastLink(url) : url
        var probe = LocationProbe()
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            probe.problem = problem(for: posixError(errno), onNetworkVolume: isOnNetworkVolume(url.path))
            return probe
        }
        probe.exists = true
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey, .volumeIsReadOnlyKey,
                                         .volumeSupportsCaseSensitiveNamesKey, .volumeLocalizedNameKey]
        let v = try? url.resourceValues(forKeys: keys)
        probe.isSymbolicLink = v?.isSymbolicLink == true || (st.st_mode & S_IFMT) == S_IFLNK
        // isAliasFileKey 对符号链接也是 true：先看 isSymbolicLink（实验 X21）
        probe.isAlias = !probe.isSymbolicLink && v?.isAliasFile == true
        probe.isDirectory = (st.st_mode & S_IFMT) == S_IFDIR
        probe.volumeReadOnly = v?.volumeIsReadOnly == true
        probe.caseSensitive = v?.volumeSupportsCaseSensitiveNames == true
        probe.volumeName = v?.volumeLocalizedName
        guard probe.isDirectory else { return probe }
        // 能不能写只靠 access(W_OK)：卷的只读标志在“/”上不对（实验 X9、X20）
        probe.writable = access(url.path, W_OK) == 0
        do {
            let children = try FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: [])
            for child in children {
                let cv = try? child.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                // 符号链接、替身都算文件（不跟进去）
                if cv?.isDirectory == true && cv?.isSymbolicLink != true {
                    probe.childFolders.insert(child.lastPathComponent)
                } else {
                    probe.childFiles.insert(child.lastPathComponent)
                }
            }
        } catch {
            probe.problem = problem(for: error, onNetworkVolume: isOnNetworkVolume(url.path))
        }
        return probe
    }

    // MARK: 建文件夹

    /// 在 parent 里建一层文件夹（NF-22、NF-50）：mkdir，权限按用户的 umask（和访达新建的一样）；同名的已经在了就失败，
    /// 绝不覆盖、不合并。name 应是去掉首尾空格后的名字（NF-17）；名字本身不合规（含“/”、空的……）直接失败，不建。在 DiskQueues 上调
    static func createFolder(named name: String, in parent: URL) -> Result<CreatedFolder, FolderIOError> {
        // 名字里带“/”时 appendingPathComponent 会变成多层，绝不能这样建
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/"), name.utf8.count <= FolderName.maxBytes else {
            return .failure(.failed(.other(posixError(EINVAL).localizedDescription)))
        }
        let url = parent.appendingPathComponent(name, isDirectory: true)
        if mkdir(url.path, 0o777) != 0 {
            let code = errno
            if code == EEXIST {
                var st = stat()
                let isDirectory = lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
                return .failure(.alreadyExists(isDirectory: isDirectory))
            }
            return .failure(.failed(problem(for: posixError(code), onNetworkVolume: isOnNetworkVolume(parent.path))))
        }
        var st = stat()
        guard lstat(url.path, &st) == 0 else {
            return .failure(.failed(problem(for: posixError(errno), onNetworkVolume: isOnNetworkVolume(parent.path))))
        }
        return .success(CreatedFolder(url: url, attributes: st))
    }

    // MARK: 删空文件夹

    /// 撤销后（或一项都没放进去时）里面还剩这些就算“空”，先删掉它们再删文件夹（NF-43、FV-68，第四部分第 1 条）。
    /// 实验 X18：exFAT、FAT32 上撤销后还会多一个 `._.DS_Store`，负责人 2026-12-14 定为也算空（规格 NF-43、FV-68）。
    /// 删 .DS_Store 时系统通常会把 `._.DS_Store` 一起删掉，删不到时 ENOENT 当成功；别的 `._文件名` 不算空
    static let leftoversCountedAsEmpty: Set<String> = [".DS_Store", "._.DS_Store"]

    /// 文件夹里的全部名字（不含“.”“..”），用 readdir 读。
    /// 不用 FileManager.contentsOfDirectory(atPath:)：它不列 `._` 开头的 AppleDouble 文件（2026-12-14 本机实测），
    /// 而 rmdir 遇到只剩 `._` 文件的文件夹会连它们一起删掉（内核删“孤立的 AppleDouble 文件”）——只看 FileManager 的结果就会把
    /// 用户没移回去的照片的 `._` 文件一起删了
    static func allNames(in path: String) throws -> [String] {
        guard let dir = opendir(path) else { throw posixError(errno) }
        defer { closedir(dir) }
        var names: [String] = []
        while let entry = readdir(dir) {
            var raw = entry.pointee.d_name
            let name = cString(&raw)
            if name != "." && name != ".." { names.append(name) }
        }
        return names
    }

    /// 只删这一步自己建、现在已经空了的文件夹。直接删，不进废纸篓（技术方案 A13）。在 DiskQueues 上调
    /// 1. 这个路径上现在的文件夹还是当初建的那个：文件编号、所在卷都对得上；对不上（或已经不在了）→ .keptReplaced
    /// 2. 列出里面全部（包括隐藏的）：空 → 第 4 步；只剩 leftoversCountedAsEmpty 里的普通文件 → 第 3 步；其他 → .keptNotEmpty
    /// 3. 删掉这几个小文件
    /// 4. rmdir：系统只删空文件夹；这期间有人放进了东西 → ENOTEMPTY → .keptNotEmpty。
    ///    注意 rmdir 会顺手删掉只剩 `._` 开头的孤立 AppleDouble 文件，所以第 2 步必须用 readdir 把它们列出来、当成“不空”
    ///    （leftoversCountedAsEmpty 里没有的都不算空）；只有第 2 步和第 4 步之间才放进来的 `._` 文件会被系统删掉
    static func removeIfEmpty(_ created: CreatedFolder, disk: Disk = .live) -> RemoveEmptyOutcome {
        let path = created.url.path
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR,
              UInt64(st.st_ino) == created.fileID, String(st.st_dev) == created.volumeID
        else { return .keptReplaced }
        let names: [String]
        do { names = try disk.listAll(path) } catch { return .failed((error as NSError).localizedDescription) }
        for name in names {
            guard leftoversCountedAsEmpty.contains(name) else { return .keptNotEmpty }
            var cst = stat()
            // 同名的是文件夹、符号链接：不是系统留下的小文件，留着
            guard lstat(path + "/" + name, &cst) == 0, (cst.st_mode & S_IFMT) == S_IFREG else { return .keptNotEmpty }
        }
        // 先删 .DS_Store，再删 `._` 开头的（同上：多半已经跟着没了）
        for name in names.sorted(by: { !$0.hasPrefix("._") && $1.hasPrefix("._") }) {
            let code = disk.unlinkFile(path + "/" + name)
            if code != 0 && code != ENOENT { return .failed(posixError(code).localizedDescription) }
        }
        let code = disk.removeDirectory(path)
        switch code {
        case 0: return .removed
        case ENOTEMPTY, EEXIST: return .keptNotEmpty
        default: return .failed(posixError(code).localizedDescription)
        }
    }

    // MARK: 挂载表

    /// 全部挂载点（getfsstat MNT_NOWAIT：只读内核的挂载表，不向文件系统要新数据，断线的网络盘上也不会卡）
    static func mounts() -> [MountRecord] {
        let n = getfsstat(nil, 0, MNT_NOWAIT)
        guard n > 0 else { return [] }
        let capacity = Int(n) + 8
        let buffer = UnsafeMutablePointer<statfs>.allocate(capacity: capacity)
        defer { buffer.deallocate() }
        let got = getfsstat(buffer, Int32(capacity * MemoryLayout<statfs>.stride), MNT_NOWAIT)
        guard got > 0 else { return [] }
        return (0..<Int(got)).map { i in
            var s = buffer[i]
            return MountRecord(mountPoint: cString(&s.f_mntonname), fsType: cString(&s.f_fstypename),
                               mountedFrom: cString(&s.f_mntfromname), flags: s.f_flags)
        }
    }

    /// 全部挂载点的路径（DiskQueues 分队用）
    static func mountPoints() -> [String] { mounts().map(\.mountPoint) }

    /// 本机盘的 DiskArbitration 描述和 APFS Role，按挂载点（实验 X9：不读盘上的文件，不弹授权框）
    static func diskRecords(for mounts: [MountRecord]) -> [String: DiskRecord] {
        guard let session = DASessionCreate(kCFAllocatorDefault) else { return [:] }
        var result: [String: DiskRecord] = [:]
        for m in mounts where m.mountedFrom.hasPrefix("/dev/") {
            let bsd = String(m.mountedFrom.dropFirst(5))
            guard let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, bsd),
                  let desc = DADiskCopyDescription(disk) as? [String: Any]
            else { continue }
            var whole: [String: Any] = [:]
            if let w = DADiskCopyWholeDisk(disk), let wd = DADiskCopyDescription(w) as? [String: Any] { whole = wd }
            func bool(_ key: CFString) -> Bool? { (desc[key as String] ?? whole[key as String]) as? Bool }
            func string(_ key: CFString) -> String? { (desc[key as String] ?? whole[key as String]) as? String }
            var record = DiskRecord()
            record.volumeName = desc[kDADiskDescriptionVolumeNameKey as String] as? String
            record.mediaRemovable = bool(kDADiskDescriptionMediaRemovableKey)
            record.mediaEjectable = bool(kDADiskDescriptionMediaEjectableKey)
            record.deviceInternal = bool(kDADiskDescriptionDeviceInternalKey)
            record.deviceProtocol = string(kDADiskDescriptionDeviceProtocolKey)
            record.deviceModel = string(kDADiskDescriptionDeviceModelKey)
            if let uuid = desc[kDADiskDescriptionVolumeUUIDKey as String], CFGetTypeID(uuid as CFTypeRef) == CFUUIDGetTypeID() {
                // swiftlint:disable:next force_cast
                record.volumeUUID = CFUUIDCreateString(nil, (uuid as! CFUUID)) as String
            }
            let media = DADiskCopyIOMedia(disk)
            if media != 0 {
                if let role = IORegistryEntryCreateCFProperty(media, "Role" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() {
                    record.roles = (role as? [String]) ?? (role as? String).map { [$0] } ?? []
                }
                IOObjectRelease(media)
            }
            result[m.mountPoint] = record
        }
        return result
    }

    /// “位置”组的卷（SB-63 至 SB-68）。在 DiskQueues 的系统队上调
    static func volumes() -> [VolumeInfo] {
        let m = mounts()
        return VolumeTable.make(mounts: m, disks: diskRecords(for: m))
    }

    /// “位置”组的卷和启动盘（边栏用：启动盘是“位置”第一行，SB-248）。在 DiskQueues 的系统队上调
    static func volumeSnapshot() -> VolumeSnapshot {
        let m = mounts()
        let disks = diskRecords(for: m)
        return VolumeSnapshot(volumes: VolumeTable.make(mounts: m, disks: disks), boot: VolumeTable.bootVolume(mounts: m, disks: disks))
    }

    // MARK: 边栏的收藏（技术方案做法 A15）

    /// 是不是一个文件夹（lstat，不跟替身）：检查不在受保护位置里的收藏还在不在（SB-62）。在 DiskQueues 上调
    static func isDirectory(atPath path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    /// 给收藏建书签，跟着改名和挪动找到它（SB-61）。受保护位置里的要等读成功过再建（建书签要碰那个文件夹，会弹框）
    static func makeBookmark(_ url: URL) -> Data? {
        try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// 解析收藏的书签：不弹界面、不去挂网络盘。返回现在的路径；解析不了返回 nil
    static func resolveBookmark(_ data: Data) -> String? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], relativeTo: nil,
                                 bookmarkDataIsStale: &stale) else { return nil }
        return VolumeTable.normalized(url.standardizedFileURL.path)
    }

    // MARK: 有没有一览能打开的文件（上一个 / 下一个文件夹，做法 A10 第 4 步）

    /// 只看直接放在这一层的文件，看到第一个一览能打开的就停（GO-15、GO-71）：隐藏的不算、打不开的格式不算，
    /// RAW、GIF、SVG、视频都算；子文件夹、包里面不看。在 DiskQueues 上调
    static func containsMedia(_ url: URL) -> MediaProbe {
        var failure: Error?
        guard let walker = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [],
            options: [.skipsHiddenFiles, .skipsSubdirectoryDescendants, .skipsPackageDescendants],
            errorHandler: { _, error in
                failure = error
                return false
            })
        else { return .unreachable }
        for case let child as URL in walker {
            guard SupportedFormats.format(forExtension: child.pathExtension) != nil else { continue }
            // 扩展名对上了才看一次是不是文件（名字像图片的文件夹不算）
            if (try? child.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory != true { return .yes }
        }
        if let failure {
            switch problem(for: failure, onNetworkVolume: isOnNetworkVolume(url.path)) {
            case .denied: return .denied
            case .missing: return .no
            case .unreachable, .other: return .unreachable
            }
        }
        return .no
    }

    /// path 所在的卷是不是网络盘（只看挂载表）
    static func isOnNetworkVolume(_ path: String) -> Bool {
        let all = mounts()
        guard let mp = VolumeTable.mountPoint(for: path, in: all.map(\.mountPoint)),
              let record = all.first(where: { $0.mountPoint == mp })
        else { return false }
        return VolumeTable.isNetwork(record)
    }

    // MARK: 重新连接网络盘（FT24，做法 A8，实验 X14）

    /// 交给系统去连收藏里没连上的网络位置（SB-146）：需要时系统自己弹登录框，钥匙串里有密码就直接连上。
    /// 回调给出挂载点（挂成了“studio-nas-1”也照实给，SB-147）；取消、连不上、超时都是 .failed（SB-148）。
    /// 实验 X14：连不上的主机约 60 秒超时（ETIMEDOUT），主机名不存在、没开共享立即 EHOSTUNREACH；整个过程不占任何线程
    static func mountServer(_ server: String) async -> MountOutcome {
        guard let url = URL(string: server), url.scheme != nil else { return .failed(EINVAL) }
        return await withCheckedContinuation { (cont: CheckedContinuation<MountOutcome, Never>) in
            let once = ResumeOnce<MountOutcome>()
            once.set(cont)
            let options = NSMutableDictionary()
            options[kNAUIOptionKey] = kNAUIOptionAllowUI
            var request: AsyncRequestID?
            let status = NetFSMountURLAsync(url as CFURL, nil, nil, nil, options, nil, &request, DispatchQueue.global(qos: .userInitiated)) { status, _, points in
                let mountPoint = (points as? [String])?.first
                if status == 0, let mountPoint {
                    once.resume(.mounted(VolumeTable.normalized(mountPoint)))
                } else {
                    // 用户在登录框里点了取消：ECANCELED 或 userCanceledErr（-128），和连不上一样处理（SB-148）
                    once.resume(.failed(status == 0 ? EIO : status))
                }
            }
            if status != 0 { once.resume(.failed(status)) }
        }
    }

    /// 退路（实验 X14 不通过时用）：交给访达去连（会多开一个访达窗口），然后等这个服务器的卷出现在挂载表里，最多等 timeout 秒
    static func mountServerViaFinder(_ server: String, timeout: Duration = .seconds(120)) async -> MountOutcome {
        guard let url = URL(string: server), url.scheme != nil else { return .failed(EINVAL) }
        let opened = await MainActor.run { NSWorkspace.shared.open(url) }
        guard opened else { return .failed(EIO) }
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let v = volumes().first(where: { VolumeTable.sameServer($0.server, server) }) {
                return .mounted(VolumeTable.normalized(v.mountPoint))
            }
            try? await Task.sleep(for: .seconds(1))
        }
        return .failed(ETIMEDOUT)
    }

    private static func cString<T>(_ tuple: inout T) -> String {
        withUnsafePointer(to: &tuple) {
            $0.withMemoryRebound(to: CChar.self, capacity: MemoryLayout<T>.size) { String(cString: $0) }
        }
    }
}

// MARK: - 推出（FT11，尽量做；实验 X15）

/// 推出的结果（SB-154、SB-157）
enum EjectOutcome: Equatable, Sendable {
    case ejected
    /// 被占用（别的应用开着上面的文件，SB-T20）
    case busy
    /// 系统给的其他原因（SB-T21）
    case failed(String)
}

extension FolderIO {
    /// 推出一个卷（技术方案 A6 第 3 步）：本机盘 DiskArbitration 先卸载整块盘上的卷、再推出整块盘，不带强制选项；
    /// 网络盘用 NSWorkspace。阻塞到系统回话为止（实验 X15：0.2–0.4 秒），在 DiskQueues 的系统队上调，不在卷自己的队上（那条可能正卡着）。
    /// 只让系统卸下这个盘，不读、不改盘上的文件（SB-193）
    static func eject(mountPoint: String, isNetwork: Bool) -> EjectOutcome {
        if isNetwork { return ejectWithWorkspace(mountPoint) }
        guard let session = DASessionCreate(kCFAllocatorDefault) else { return .failed(posixError(ENODEV).localizedDescription) }
        let queue = DispatchQueue(label: "yilan.eject")
        DASessionSetDispatchQueue(session, queue)
        defer { DASessionSetDispatchQueue(session, nil) }
        guard let volume = DADiskCreateFromVolumePath(kCFAllocatorDefault, session, URL(fileURLWithPath: mountPoint, isDirectory: true) as CFURL)
        else { return ejectWithWorkspace(mountPoint) }
        let whole = DADiskCopyWholeDisk(volume) ?? volume
        let unmount = DACall()
        DADiskUnmount(whole, DADiskUnmountOptions(kDADiskUnmountOptionWhole), { _, dissenter, context in
            DACall.from(context).finish(dissenter)
        }, unmount.context)
        let unmounted = unmount.wait()
        if let status = unmounted.status { return classify(daStatus: status, message: unmounted.message) }
        // APFS 的卷挂在系统合成出来的容器盘上（例如 disk9），推它推不掉底下真正的盘（disk8）：
        // 要推的是装着这个容器的物理盘，和访达、diskutil eject 一样（验收发现：APFS 的移动硬盘、映像推出后还挂着）
        let target = physicalStore(of: whole, session: session) ?? whole
        let eject = DACall()
        DADiskEject(target, DADiskEjectOptions(kDADiskEjectOptionDefault), { _, dissenter, context in
            DACall.from(context).finish(dissenter)
        }, eject.context)
        let ejected = eject.wait()
        // 卷已经卸下、只是整块盘推不出（读卡器里的卡常见）：照样算推出了，卷已经从“位置”消失
        if ejected.status != nil { Log.app.error("卷已卸下，推出整块盘失败：\(ejected.message ?? "", privacy: .public)") }
        return .ejected
    }

    /// 推出这个卷时会一起卸下的已挂载卷（v0.8 RV-03）：和它在同一块整盘上（APFS 的卷按同一个容器，也就是 DADiskCopyWholeDisk
    /// 相同；不是 APFS 的按同一块物理盘），`eject` 卸的就是这一组（kDADiskUnmountOptionWhole）。总含它自己。
    /// 网络盘、不是挂载点、查不到时只有它自己。只问 DiskArbitration 和内核挂载表，不读盘上的文件；在 DiskQueues 的系统队上调
    static func ejectGroup(mountPoint: String, isNetwork: Bool) -> [String] {
        guard !isNetwork, let session = DASessionCreate(kCFAllocatorDefault) else { return [mountPoint] }
        let target = VolumeTable.normalized(mountPoint)
        let all = mounts()
        // 只认真正的挂载点：DADiskCreateFromVolumePath 给一个普通文件夹也会回它所在的盘
        guard let own = all.first(where: { VolumeTable.normalized($0.mountPoint) == target }), own.mountedFrom.hasPrefix("/dev/"),
              let wholeName = wholeDiskName(bsd: String(own.mountedFrom.dropFirst(5)), session: session)
        else { return [mountPoint] }
        var group = [mountPoint]
        for m in all where m.mountedFrom.hasPrefix("/dev/") && VolumeTable.normalized(m.mountPoint) != target {
            if wholeDiskName(bsd: String(m.mountedFrom.dropFirst(5)), session: session) == wholeName { group.append(m.mountPoint) }
        }
        return group
    }

    /// 这个 BSD 设备所在整块盘的名字（disk4s1 → disk4；APFS 的卷 → 合成的容器盘）
    private static func wholeDiskName(bsd: String, session: DASession) -> String? {
        guard let disk = DADiskCreateFromBSDName(kCFAllocatorDefault, session, bsd) else { return nil }
        let whole = DADiskCopyWholeDisk(disk) ?? disk
        return DADiskGetBSDName(whole).map { String(cString: $0) }
    }

    /// APFS 合成盘底下的物理盘：顺着 IOKit 的服务树往上找第一个“整块盘”的 IOMedia（合成盘 → 容器 → 分区 → 物理盘）。
    /// 不是 APFS 合成盘（上面没有别的整块盘）时返回 nil，照旧推 `whole`
    static func physicalStore(of whole: DADisk, session: DASession) -> DADisk? {
        let media = DADiskCopyIOMedia(whole)
        guard media != 0 else { return nil }
        var entry = media
        IOObjectRetain(entry)
        defer { IOObjectRelease(media) }
        while true {
            var parent: io_registry_entry_t = 0
            let got = IORegistryEntryGetParentEntry(entry, kIOServicePlane, &parent)
            IOObjectRelease(entry)
            guard got == KERN_SUCCESS else { return nil }
            if IOObjectConformsTo(parent, "IOMedia") != 0,
               (IORegistryEntryCreateCFProperty(parent, "Whole" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Bool) == true {
                defer { IOObjectRelease(parent) }
                return DADiskCreateFromIOMedia(kCFAllocatorDefault, session, parent)
            }
            entry = parent
        }
    }

    /// DiskArbitration 回的状态分成“被占用”和其他（实验 X15：被占用时回的是 unix_err(EBUSY) = 0xC010，不是 kDAReturnBusy）
    static func classify(daStatus status: DAReturn, message: String?) -> EjectOutcome {
        let raw = UInt32(bitPattern: status)
        if status == DAReturn(kDAReturnBusy) { return .busy }
        // unix_err(errno) = 0xC000 | errno
        if raw & 0xFFFF_C000 == 0xC000 {
            let code = Int32(raw & 0x3FFF)
            if code == EBUSY { return .busy }
            return .failed(message.flatMap { $0.isEmpty ? nil : $0 } ?? posixError(code).localizedDescription)
        }
        if let message, !message.isEmpty { return .failed(message) }
        return .failed(String(format: "0x%08X", raw))
    }

    /// NSWorkspace 抛的错分成“被占用”和其他（实验 X15：被占用时是 NSOSStatusErrorDomain -47，fBsyErr）
    static func classify(workspaceError error: Error) -> EjectOutcome {
        let ns = error as NSError
        if ns.domain == NSOSStatusErrorDomain, ns.code == -47 { return .busy }
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(EBUSY) { return .busy }
        return .failed(ns.localizedDescription)
    }

    private static func ejectWithWorkspace(_ mountPoint: String) -> EjectOutcome {
        do {
            try NSWorkspace.shared.unmountAndEjectDevice(at: URL(fileURLWithPath: mountPoint, isDirectory: true))
            return .ejected
        } catch {
            return classify(workspaceError: error)
        }
    }
}

/// 一次 DiskArbitration 回调：等它回来，取 dissenter 的状态和文字
private final class DACall: @unchecked Sendable {
    private let done = DispatchSemaphore(value: 0)
    private(set) var status: DAReturn?
    private(set) var message: String?

    var context: UnsafeMutableRawPointer { Unmanaged.passRetained(self).toOpaque() }

    static func from(_ context: UnsafeMutableRawPointer?) -> DACall {
        Unmanaged<DACall>.fromOpaque(context!).takeRetainedValue()
    }

    func finish(_ dissenter: DADissenter?) {
        if let dissenter {
            status = DADissenterGetStatus(dissenter)
            message = DADissenterGetStatusString(dissenter) as String?
        }
        done.signal()
    }

    /// 等系统回话；30 秒还没回算失败（不会发生在本机盘上，保险）
    func wait() -> (status: DAReturn?, message: String?) {
        if done.wait(timeout: .now() + 30) == .timedOut { return (DAReturn(kDAReturnError), FolderIO.posixError(ETIMEDOUT).localizedDescription) }
        return (status, message)
    }
}

// MARK: - DiskQueues

/// 每个卷一条读盘队（技术方案 A5）。不用 Task.detached：读断线的网络盘时系统调用会阻塞几十秒，
/// 它占的是 Swift 并发的公共线程（和 CPU 核数一样多），点几下断线的盘就可能把公共线程占满，连解码缩略图都停下来。
/// 这里每条队是自己的 OperationQueue（最多同时 2 个），一个网络盘卡住只卡它自己那条队
final class DiskQueues: @unchecked Sendable {
    static let shared = DiskQueues()

    enum Priority: Sendable {
        /// 用户在等的（打开文件夹、展开边栏）
        case user
        /// 后台顺手做的（启动后重读展开过的层、监视后的重列）
        case utility
    }

    /// 每条队最多同时几个任务
    static let width = 2

    private let lock = NSLock()
    private var queues: [String: OperationQueue] = [:]
    /// 取挂载点（测试换成固定的表）
    private let mountPoints: @Sendable () -> [String]

    private let width: Int

    init(width: Int = DiskQueues.width, mountPoints: @escaping @Sendable () -> [String] = { FolderIO.mountPoints() }) {
        self.width = width
        self.mountPoints = mountPoints
    }

    /// url 归哪条队：它所在卷的挂载点（纯字符串匹配，按路径分段比，实验 X9）
    func queueKey(for url: URL) -> String {
        VolumeTable.mountPoint(for: url.standardizedFileURL.path, in: mountPoints()) ?? "/"
    }

    /// 不按卷分的一条专门的队（列挂载表、推出：不在可能正卡着的卷队上做）
    static let systemKey = "\u{0}system"

    private func queue(_ key: String) -> OperationQueue {
        lock.lock()
        defer { lock.unlock() }
        if let q = queues[key] { return q }
        let q = OperationQueue()
        q.name = "yilan.disk \(key)"
        q.maxConcurrentOperationCount = width
        queues[key] = q
        return q
    }

    private func enqueue(_ key: String, priority: Priority, _ block: @escaping @Sendable () -> Void) {
        let op = BlockOperation(block: block)
        op.queuePriority = priority == .user ? .high : .low
        op.qualityOfService = priority == .user ? .userInitiated : .utility
        queue(key).addOperation(op)
    }

    /// 在 url 所在卷的队上做 work，做完回来
    func run<T: Sendable>(for url: URL, priority: Priority = .user, _ work: @escaping @Sendable () -> T) async -> T {
        let key = queueKey(for: url)
        return await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
            enqueue(key, priority: priority) { continuation.resume(returning: work()) }
        }
    }

    /// 带期限：到期返回 nil，后台那次照跑、结果丢掉（第三部分数“那里现在有 N 项”用，FV-102）
    func run<T: Sendable>(for url: URL, deadline: Duration, _ work: @escaping @Sendable () -> T) async -> T? {
        let key = queueKey(for: url)
        let once = ResumeOnce<T?>()
        let (seconds, atto) = deadline.components
        let delay = Double(seconds) + Double(atto) / 1e18
        return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            once.set(continuation)
            enqueue(key, priority: .user) { once.resume(work()) }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + max(0, delay)) { once.resume(nil) }
        }
    }

    /// 在专门的系统队上做（列挂载表、推出）
    func runSystem<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { (continuation: CheckedContinuation<T, Never>) in
            enqueue(Self.systemKey, priority: .user) { continuation.resume(returning: work()) }
        }
    }
}

/// 只接一次的 continuation：先到的（结果或期限）算数，后到的丢掉
private final class ResumeOnce<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?
    private var pending: T?
    private var done = false

    func set(_ c: CheckedContinuation<T, Never>) {
        lock.lock()
        if done, let value = pending {
            pending = nil
            lock.unlock()
            c.resume(returning: value)
            return
        }
        continuation = c
        lock.unlock()
    }

    func resume(_ value: T) {
        lock.lock()
        guard !done else { lock.unlock(); return }
        done = true
        if let c = continuation {
            continuation = nil
            lock.unlock()
            c.resume(returning: value)
        } else {
            pending = value
            lock.unlock()
        }
    }
}
