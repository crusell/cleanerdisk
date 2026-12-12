import Darwin

/// Nothing in this process downloads from iCloud or another sync provider (PLAN 4.7): opening a file or folder whose
/// contents are only in the cloud fails instead.
public enum CloudPolicy {
    /// First thing in `main`.
    public static func apply() {
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }

    public static var isApplied: Bool {
        getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS) == IOPOL_MATERIALIZE_DATALESS_FILES_OFF
    }
}
