import SwiftUI

/// Saves a video file to the Files app (On My iPhone > MOVFinder), with progress.
@MainActor
final class Downloader: NSObject, ObservableObject, URLSessionDownloadDelegate {
    enum State: Equatable {
        case idle, downloading(Double), done(String), failed(String)
    }

    @Published private(set) var state: State = .idle
    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private var fileName = "Video.mp4"

    var isBusy: Bool { if case .downloading = state { return true } else { return false } }

    /// Streams (HLS, DASH) are many small pieces, not one file, so they cannot be saved this way.
    static func canSave(_ link: VideoLink) -> Bool { ![.hls, .dash].contains(link.kind) }

    /// The file's ending: the link's own when it is a video type, otherwise mp4.
    static func fileExtension(for link: VideoLink) -> String {
        let ext = link.url.pathExtension.lowercased()
        return ["mp4", "m4v", "mov", "webm", "mkv"].contains(ext) ? ext : "mp4"
    }

    func start(_ link: VideoLink, title: String, access: SiteAccess) {
        guard !isBusy else { return }
        guard Self.canSave(link) else {
            state = .failed("This video is a stream, so it cannot be saved as a file.")
            return
        }
        let ext = Self.fileExtension(for: link)
        let clean = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        fileName = (clean.isEmpty ? "Video" : String(clean.prefix(80))) + "." + ext
        state = .downloading(0)
        session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
        var request = access.request(for: link.url)
        request.timeoutInterval = 60
        request.setValue(nil, forHTTPHeaderField: "Accept-Encoding")
        task = session?.downloadTask(with: request)
        task?.resume()
    }

    func cancel() {
        task?.cancel()
        session?.invalidateAndCancel()
        state = .idle
    }

    func reset() { if !isBusy { state = .idle } }

    // MARK: URLSessionDownloadDelegate

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                                totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        Task { @MainActor in if self.isBusy { self.state = .downloading(fraction) } }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        let response = downloadTask.response as? HTTPURLResponse
        let status = response?.statusCode ?? 200
        let type = (response?.mimeType ?? "").lowercased()
        let size = (try? FileManager.default.attributesOfItem(atPath: location.path)[.size] as? Int64) ?? 0
        // A web page or error saved under a video name is not a video.
        if type.hasPrefix("text/") || type.contains("json") || type.contains("html") {
            Task { @MainActor in self.state = .failed("The website sent a web page, not a video file.") }
            return
        }
        // A stream's playlist is a small text file listing the video's pieces, not the video.
        let head = String(decoding: ((try? Data(contentsOf: location, options: .mappedIfSafe)) ?? Data()).prefix(64),
                          as: UTF8.self)
        if type.contains("mpegurl") || head.hasPrefix("#EXTM3U") || head.contains("<MPD") {
            Task { @MainActor in
                self.state = .failed("This video is a stream, so it can be watched here but not saved as one file.")
            }
            return
        }
        let tiny = size < 2_000_000
        // The file must be moved now; it is deleted when this method returns.
        let staged = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let moved = status < 400 && (try? FileManager.default.moveItem(at: location, to: staged)) != nil
        Task { @MainActor in
            guard moved else { self.state = .failed("The website refused the download."); return }
            do {
                let folder = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask,
                                                         appropriateFor: nil, create: true)
                var target = folder.appendingPathComponent(self.fileName)
                var copy = 2
                while FileManager.default.fileExists(atPath: target.path) {
                    let base = (self.fileName as NSString).deletingPathExtension
                    target = folder.appendingPathComponent("\(base) \(copy).\((self.fileName as NSString).pathExtension)")
                    copy += 1
                }
                try FileManager.default.moveItem(at: staged, to: target)
                self.state = tiny
                    ? .failed("Saved, but it is only \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file)), so it is probably a short clip or preview, not the full movie.")
                    : .done(target.lastPathComponent)
            } catch {
                self.state = .failed("Could not save the file: \(error.localizedDescription)")
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        // A session keeps its delegate alive until told to stop.
        session.finishTasksAndInvalidate()
        guard let error, (error as NSError).code != NSURLErrorCancelled else { return }
        Task { @MainActor in self.state = .failed("Download failed: \(error.localizedDescription)") }
    }
}

extension Downloader {
    /// Saves a file copy of the video; a stream is swapped for a file copy when the page has one.
    func start(_ video: VideoLink, from browser: Browser) {
        Task {
            let title = browser.source?.name ?? video.fileName
            let sources = await browser.castSources(for: video)
            let pick = sources.first { Downloader.canSave($0.link) }
            start(pick?.link ?? video, title: title, access: pick?.access ?? SiteAccess())
        }
    }
}

/// The Download button and its progress, shown under the video's other actions.
struct DownloadButton: View {
    @ObservedObject var downloader: Downloader
    let begin: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            switch downloader.state {
            case .idle:
                TileButton(title: "Download", icon: "arrow.down.circle", action: begin)
            case .downloading(let fraction):
                ProgressView(value: fraction) {
                    Text("Downloading \(Int(fraction * 100))%").font(.footnote)
                }
                Button("Cancel") { downloader.cancel() }.font(.footnote)
            case .done(let name):
                Label("Saved “\(name)”", systemImage: "checkmark.circle.fill")
                    .font(.footnote).foregroundStyle(.green).multilineTextAlignment(.center)
                Text("Find it in Files › On My iPhone › MOVFinder").font(.caption).foregroundStyle(.secondary)
            case .failed(let message):
                Text(message).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                Button("Try again") { downloader.reset() }.font(.footnote)
            }
        }
    }
}
