import Darwin

/// Stops this process from ever making iCloud (or any File Provider, such as
/// Google Drive) download a file. With the policy on, touching a cloud
/// placeholder fails with an error instead of fetching it from the network.
public enum DatalessPolicy {
    public static func forbidDownloads() {
        setiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
    }

    public static var downloadsForbidden: Bool {
        getiopolicy_np(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES, IOPOL_SCOPE_PROCESS)
            == IOPOL_MATERIALIZE_DATALESS_FILES_OFF
    }
}
