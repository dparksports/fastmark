import Foundation

/// Lightweight `DispatchSourceFileSystemObject` watcher for live reload
/// with debouncing (handles atomic editor saves that rename over the target).
final class FileWatcher {
    private var source: DispatchSourceFileSystemObject?
    private var fileDescriptor: CInt = -1
    private var watchedURL: URL?
    private var debounceWorkItem: DispatchWorkItem?
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) {
        self.onChange = onChange
    }

    deinit {
        stop()
    }

    func watch(_ url: URL) {
        stop()
        watchedURL = url
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else { return }
        fileDescriptor = fd

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: DispatchQueue.global(qos: .utility)
        )
        src.setEventHandler { [weak self] in
            self?.scheduleReload(reopen: src.data.contains(.rename) || src.data.contains(.delete))
        }
        src.setCancelHandler { [fd] in
            close(fd)
        }
        source = src
        src.resume()
    }

    func stop() {
        debounceWorkItem?.cancel()
        debounceWorkItem = nil
        source?.cancel()
        source = nil
        fileDescriptor = -1
        watchedURL = nil
    }

    private func scheduleReload(reopen: Bool) {
        debounceWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if reopen, let url = self.watchedURL {
                DispatchQueue.main.async {
                    self.watch(url)
                    self.onChange()
                }
            } else {
                DispatchQueue.main.async {
                    self.onChange()
                }
            }
        }
        debounceWorkItem = item
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.12, execute: item)
    }
}
