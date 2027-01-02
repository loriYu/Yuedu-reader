import SwiftUI

/// 书库索引条目卡片：标题、作者、状态、大小、字数、标签，展开后显示简介/最新章节/路径。
struct CatalogCard: View {
    let entry: CatalogEntry
    let expanded: Bool
    let copied: Bool
    var isDownloading = false
    var isDownloaded = false
    let onToggle: () -> Void
    let onCopy: () -> Void
    let onDownload: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DSSpacing.sm) {
            HStack(alignment: .top, spacing: DSSpacing.sm) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.title)
                        .font(DSFont.headline)
                        .foregroundStyle(DSColor.textPrimary)
                        .lineLimit(2)
                    if !entry.displayFileName.isEmpty {
                        Text(entry.displayFileName)
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.textSecondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: DSSpacing.sm)
                Button(action: onDownload) {
                    if isDownloading {
                        ProgressView()
                            .controlSize(.small)
                            .padding(.horizontal, DSSpacing.sm)
                            .padding(.vertical, DSSpacing.xs)
                    } else {
                        Text(isDownloaded ? "已下载" : "下载")
                            .font(DSFont.footnote)
                            .padding(.horizontal, DSSpacing.sm)
                            .padding(.vertical, DSSpacing.xs)
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(DSColor.separator, lineWidth: 1))
                    }
                }
                .buttonStyle(.plain)
                .disabled(isDownloading || isDownloaded)
                .foregroundStyle(DSColor.textSecondary)
            }

            HStack(spacing: DSSpacing.sm) {
                Text(entry.author.isEmpty ? "—" : entry.author)
                    .font(DSFont.footnote)
                    .foregroundStyle(DSColor.textPrimary)
                statusBadge
                if entry.sizeBytes > 0 {
                    Text("大小 \(CatalogEntry.formatSize(entry.sizeBytes))")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textSecondary)
                }
                if entry.wordCount > 0 {
                    Text("\(CatalogEntry.formatWordCount(entry.wordCount))字")
                        .font(DSFont.caption)
                        .foregroundStyle(DSColor.textSecondary)
                }
            }

            if !entry.tags.isEmpty {
                tagsRow
            }

            if expanded {
                VStack(alignment: .leading, spacing: DSSpacing.xs) {
                    if !entry.summary.isEmpty {
                        Text(entry.summary)
                            .font(DSFont.footnote)
                            .foregroundStyle(DSColor.textSecondary)
                            .lineLimit(nil)
                    }
                    if !entry.latestChapter.isEmpty {
                        Text("更新至 \(entry.latestChapter)")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                    if entry.chapterCount > 0 {
                        Text("章节 \(entry.chapterCount)")
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                    if !entry.relPath.isEmpty {
                        Text(entry.relPath)
                            .font(DSFont.caption)
                            .foregroundStyle(DSColor.textSecondary)
                    }
                }
                .padding(.top, DSSpacing.xs)
            }

            HStack(spacing: DSSpacing.sm) {
                Button(action: onToggle) {
                    Text(entry.summary.isEmpty ? "展开详情" : "展开简介")
                        .font(DSFont.footnote)
                        .padding(.horizontal, DSSpacing.sm)
                        .padding(.vertical, DSSpacing.xs)
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(DSColor.separator, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .foregroundStyle(DSColor.textSecondary)

                Button(action: onCopy) {
                    Text(copied ? "已复制" : "复制路径")
                        .font(DSFont.footnote)
                        .padding(.horizontal, DSSpacing.sm)
                        .padding(.vertical, DSSpacing.xs)
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(DSColor.separator, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .foregroundStyle(copied ? .green : DSColor.textSecondary)

                Spacer()
            }
        }
        .padding(DSSpacing.md)
        .background(DSColor.neutralControlFill, in: RoundedRectangle(cornerRadius: 12))
    }

    private var statusBadge: some View {
        Text(entry.status.rawValue)
            .font(DSFont.caption)
            .padding(.horizontal, DSSpacing.xs)
            .padding(.vertical, 2)
            .background(statusColor.opacity(0.12), in: Capsule())
            .foregroundStyle(statusColor)
    }

    private var statusColor: Color {
        switch entry.status {
        case .completed: return .green
        case .ongoing: return .orange
        case .unknown: return .gray
        }
    }

    private var tagsRow: some View {
        HStack(spacing: DSSpacing.xs) {
            ForEach(entry.tags, id: \.self) { tag in
                Text(tag)
                    .font(DSFont.caption)
                    .padding(.horizontal, DSSpacing.xs)
                    .padding(.vertical, 1)
                    .background(DSColor.groupedBackground, in: Capsule())
                    .foregroundStyle(DSColor.textSecondary)
            }
        }
    }
}
