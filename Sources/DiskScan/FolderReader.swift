import Darwin
import DiskCore

/// One entry as the file system reported it, before the scanner's rules (PLAN 4.1) apply.
struct RawEntry {
    var kind: NodeKind = .other
    var device: Int32 = 0
    /// `st_flags`: hidden, restricted, dataless.
    var fileFlags: UInt32 = 0
    var fileID: UInt64 = 0
    /// Seconds since 1970.
    var modified: Int = 0
    var linkCount: UInt32 = 1
    var logical: UInt64 = 0
    var allocated: UInt64 = 0
    var mountPoint = false
    /// Only from the bulk call; nil when unknown.
    var privateSize: UInt64?
    var cloneID: UInt64?
    var extFlags: UInt64 = 0
    var error: Int32 = 0
}

/// Reads the entries of one open folder. Both readers return 0 when done, or an errno.
enum FolderReader {
    static let bufferSize = 256 * 1024

    private static let attributes: attrlist = {
        var list = attrlist()
        list.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        list.commonattr = attrgroup_t(ATTR_CMN_RETURNED_ATTRS) | attrgroup_t(
            ATTR_CMN_NAME | ATTR_CMN_ERROR | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE | ATTR_CMN_MODTIME | ATTR_CMN_FLAGS
                | ATTR_CMN_FILEID)
        list.dirattr = attrgroup_t(ATTR_DIR_MOUNTSTATUS)
        list.fileattr = attrgroup_t(ATTR_FILE_LINKCOUNT | ATTR_FILE_TOTALSIZE | ATTR_FILE_ALLOCSIZE)
        // With FSOPT_ATTR_CMN_EXTENDED the fork group carries the extended common attributes.
        list.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE | ATTR_CMNEXT_CLONEID | ATTR_CMNEXT_EXT_FLAGS)
        return list
    }()

    /// `getattrlistbulk`. Fields are read by the returned-attributes bitmap, so only what came back is parsed.
    /// `ENOTSUP` or `EINVAL` on the first call means the volume needs `readEach`.
    static func bulk(_ fd: Int32, buffer: UnsafeMutableRawPointer,
                     _ each: (UnsafeBufferPointer<UInt8>, RawEntry) -> Void) -> Int32 {
        var list = attributes
        while true {
            let count = getattrlistbulk(fd, &list, buffer, bufferSize, UInt64(FSOPT_ATTR_CMN_EXTENDED))
            if count == 0 { return 0 }
            if count < 0 { return errno }
            var entry = buffer
            for _ in 0..<count {
                parse(entry, each)
                entry += Int(entry.load(as: UInt32.self))
            }
        }
    }

    private static func parse(_ start: UnsafeMutableRawPointer, _ each: (UnsafeBufferPointer<UInt8>, RawEntry) -> Void) {
        var p = UnsafeRawPointer(start) + 4
        func next<T>(_: T.Type) -> T {
            defer { p += MemoryLayout<T>.size }
            return p.loadUnaligned(as: T.self)
        }
        let returned = next(attribute_set_t.self)
        func has(_ group: attrgroup_t, _ bit: Int32) -> Bool { group & attrgroup_t(bit) != 0 }
        var raw = RawEntry()
        if has(returned.commonattr, ATTR_CMN_ERROR) { raw.error = Int32(bitPattern: next(UInt32.self)) }
        let nameField = p
        let nameRef = next(attrreference_t.self)
        if has(returned.commonattr, ATTR_CMN_DEVID) { raw.device = next(Int32.self) }
        if has(returned.commonattr, ATTR_CMN_OBJTYPE) {
            switch Int(next(UInt32.self)) {
            case Int(VREG.rawValue): raw.kind = .file
            case Int(VDIR.rawValue): raw.kind = .folder
            case Int(VLNK.rawValue): raw.kind = .symlink
            default: raw.kind = .other
            }
        }
        if has(returned.commonattr, ATTR_CMN_MODTIME) { raw.modified = next(timespec.self).tv_sec }
        if has(returned.commonattr, ATTR_CMN_FLAGS) { raw.fileFlags = next(UInt32.self) }
        if has(returned.commonattr, ATTR_CMN_FILEID) { raw.fileID = next(UInt64.self) }
        if has(returned.dirattr, ATTR_DIR_MOUNTSTATUS) {
            raw.mountPoint = next(UInt32.self) & UInt32(DIR_MNTSTATUS_MNTPOINT | DIR_MNTSTATUS_TRIGGER) != 0
        }
        if has(returned.fileattr, ATTR_FILE_LINKCOUNT) { raw.linkCount = next(UInt32.self) }
        if has(returned.fileattr, ATTR_FILE_TOTALSIZE) { raw.logical = UInt64(clamping: next(Int64.self)) }
        if has(returned.fileattr, ATTR_FILE_ALLOCSIZE) { raw.allocated = UInt64(clamping: next(Int64.self)) }
        if has(returned.forkattr, ATTR_CMNEXT_PRIVATESIZE) { raw.privateSize = UInt64(clamping: next(Int64.self)) }
        if has(returned.forkattr, ATTR_CMNEXT_CLONEID) { raw.cloneID = next(UInt64.self) }
        if has(returned.forkattr, ATTR_CMNEXT_EXT_FLAGS) { raw.extFlags = next(UInt64.self) }
        // attr_length counts the closing NUL.
        let name = UnsafeBufferPointer(start: (nameField + Int(nameRef.attr_dataoffset)).assumingMemoryBound(to: UInt8.self),
                                       count: max(Int(nameRef.attr_length) - 1, 0))
        each(name, raw)
    }

    /// The fallback for volumes without the bulk call: `readdir` and `fstatat`. The caller still closes `fd`.
    static func readEach(_ fd: Int32, _ each: (UnsafeBufferPointer<UInt8>, RawEntry) -> Void) -> Int32 {
        let copy = dup(fd)
        guard copy >= 0 else { return errno }
        guard let dir = fdopendir(copy) else {
            let error = errno
            close(copy)
            return error
        }
        defer { closedir(dir) }
        while true {
            errno = 0
            guard let item = readdir(dir) else { return errno }
            let length = Int(item.pointee.d_namlen)
            withUnsafeBytes(of: &item.pointee.d_name) { bytes in
                let name = UnsafeBufferPointer(start: bytes.baseAddress!.assumingMemoryBound(to: UInt8.self), count: length)
                if name.elementsEqual([46]) || name.elementsEqual([46, 46]) { return }  // "." and ".."
                var raw = RawEntry()
                var info = stat()
                if fstatat(dirfd(dir), bytes.baseAddress!.assumingMemoryBound(to: CChar.self), &info, AT_SYMLINK_NOFOLLOW) != 0 {
                    if errno == ENOENT { return }
                    raw.error = errno
                    raw.kind = item.pointee.d_type == DT_DIR ? .folder : item.pointee.d_type == DT_LNK ? .symlink
                        : item.pointee.d_type == DT_REG ? .file : .other
                } else {
                    switch info.st_mode & S_IFMT {
                    case S_IFREG: raw.kind = .file
                    case S_IFDIR: raw.kind = .folder
                    case S_IFLNK: raw.kind = .symlink
                    default: raw.kind = .other
                    }
                    raw.device = info.st_dev
                    raw.fileFlags = info.st_flags
                    raw.fileID = info.st_ino
                    raw.modified = info.st_mtimespec.tv_sec
                    raw.linkCount = UInt32(info.st_nlink)
                    if raw.kind != .folder {
                        raw.logical = UInt64(clamping: info.st_size)
                        raw.allocated = UInt64(clamping: info.st_blocks) * 512
                    }
                }
                each(name, raw)
            }
        }
    }
}
