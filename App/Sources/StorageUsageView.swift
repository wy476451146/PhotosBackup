import SwiftUI
import UniformTypeIdentifiers

struct StorageUsageView: View {
    @EnvironmentObject private var account: PhotosAccount
    @EnvironmentObject private var queue: UploadQueue
    @State private var snapshot: AppStorageSnapshot?
    @State private var isCleaning = false
    @State private var exportDocument: BackupHistoryDocument?
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var historyMessage: String?

    var body: some View {
        List {
            Section("Photos Backup 已使用") {
                storageRow("待上传副本", bytes: snapshot?.stagedUploads)
                storageRow("备份历史记录与队列", bytes: snapshot?.backupRecords)
                storageRow("已完成的传输回执", bytes: snapshot?.transferResults)
            }

            Section("System-managed") {
                storageRow("网络与网页缓存", bytes: snapshot?.caches)
            }

            Section {
                Button {
                    prepareExport()
                } label: {
                    Label("导出备份历史记录", systemImage: "square.and.arrow.up")
                }
                .disabled(!account.status.isUsable)

                Button {
                    showImporter = true
                } label: {
                    Label("导入备份历史记录", systemImage: "square.and.arrow.down")
                }
                .disabled(!account.status.isUsable)

                if let historyMessage {
                    Text(historyMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("备份历史记录")
            } footer: {
                Text("将已备份项目（及 Google 相册链接）的列表导出为一个不含凭据或照片的小型 JSON 文件。重新安装应用或更换签名证书后导入它，即可避免重新检查整个图库。")
            }

            Section {
                Button {
                    cleanUp()
                } label: {
                    HStack {
                        Label("清理未使用的数据", systemImage: "sparkles")
                        Spacer()
                        if isCleaning { ProgressView() }
                    }
                }
                .disabled(isCleaning)
            } footer: {
                Text("清理会删除缓存、旧的孤立传输回执，以及不属于当前队列的上传副本。它会保留待上传的内容、你的 Google 账号，以及用于防止重复备份的那一小份历史记录。")
            }

            Section("保留的内容") {
                Text("在 Google 确认备份完成之前，待上传内容会保留一份完整尺寸的本地副本。因此，大型视频是临时存储占用的主要来源。")
                Text("备份历史记录保存的是与账号关联的 PhotoKit 标识符。它占用的空间远小于媒体文件本身，并能避免每次扫描时重复上传相同的照片。")
            }
        }
        .navigationTitle("存储空间")
        .navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
        .refreshable { await refresh() }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: .json,
            defaultFilename: "PhotosBackup-History"
        ) { result in
            switch result {
            case .success:
                historyMessage = "已导出 \(queue.completedSourceCount.formatted()) 条已备份项目的记录。"
                DiagnosticEventLog.shared.record(
                    "storage",
                    "已导出备份历史记录（\(queue.completedSourceKeys.count) 个账本键）"
                )
            case .failure(let error):
                historyMessage = "导出失败：\(error.localizedDescription)"
            }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            importHistory(result)
        }
    }

    @ViewBuilder
    private func storageRow(_ title: String, bytes: Int64?) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let bytes {
                Text(bytes.formatted(.byteCount(style: .file)))
                    .foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
    }

    private func cleanUp() {
        guard !isCleaning else { return }
        isCleaning = true
        let files = queue.retainedStagingURLs
        let transferIDs = queue.retainedTransferIDs
        let before = snapshot?.total
        Task {
            await AppStorageUsage.cleanUp(retaining: files, transferIDs: transferIDs)
            await refresh()
            if let before, let after = snapshot?.total {
                DiagnosticEventLog.shared.record(
                    "storage",
                    "已清理未使用的数据；释放了 \(DiagnosticProcessInfo.bytes(max(0, before - after)))"
                )
            }
            isCleaning = false
        }
    }

    private func prepareExport() {
        guard let email = account.status.email else { return }
        let albums = GoogleAlbumRegistry().albums(for: email)
        let archive = BackupHistoryArchive(
            completedSourceKeys: Array(queue.completedSourceKeys),
            googleAlbums: albums
        )
        do {
            exportDocument = try BackupHistoryDocument(archive: archive)
            historyMessage = nil
            showExporter = true
        } catch {
            historyMessage = "无法准备导出：\(error.localizedDescription)"
        }
    }

    private func importHistory(_ result: Result<URL, Error>) {
        guard let email = account.status.email else { return }
        switch result {
        case .failure(let error):
            historyMessage = "无法打开该文件：\(error.localizedDescription)"
        case .success(let url):
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let archive = try BackupHistoryArchive.decode(data)
                let importedKeys = queue.importCompletedSourceKeys(archive.completedSourceKeys)
                let importedAlbums = (try? GoogleAlbumRegistry().merge(archive.googleAlbums, for: email)) ?? 0
                historyMessage = "已导入 \(importedKeys.formatted()) 条新的历史记录"
                    + (importedAlbums > 0 ? "和 \(importedAlbums.formatted()) 个相册链接。" : "。")
                Task { await refresh() }
            } catch {
                historyMessage = "导入失败：\(error.localizedDescription)"
            }
        }
    }

    private func refresh() async {
        snapshot = await AppStorageUsage.measure()
    }
}
