import Foundation
import Testing
@testable import yuedu_app

/// WebDAV PROPFIND (Depth=1) 目录列举解析：抽取文件相对路径与大小，剔除目录条目，
/// 并对 URL 编码的 href 解码。不连服务器。
@Suite("WebDAV drive listing parser")
struct WebDAVListingParserTests {

    private let sample = """
    <?xml version="1.0" encoding="utf-8"?>
    <d:multistatus xmlns:d="DAV:">
      <d:response>
        <d:href>/yuedu/books/</d:href>
        <d:propstat><d:prop><d:getcontentlength>0</d:getcontentlength></d:prop></d:propstat>
      </d:response>
      <d:response>
        <d:href>/yuedu/books/%E4%B9%A6%E5%90%8D-%E4%BD%9C%E8%80%85.txt</d:href>
        <d:propstat><d:prop><d:getcontentlength>1234</d:getcontentlength></d:prop></d:propstat>
      </d:response>
      <d:response>
        <d:href>/yuedu/books/AO3/ao3-book-author.txt</d:href>
        <d:propstat><d:prop><d:getcontentlength>5678</d:getcontentlength></d:prop></d:propstat>
      </d:response>
    </d:multistatus>
    """

    @Test func parsesFilesAndSizesDropsDirectories() {
        let entries = WebDAVListingParser.parse(data: Data(sample.utf8), basePath: "/yuedu/books/")
        #expect(entries.count == 2)

        let root = entries.first { $0.relativePath == "AO3/ao3-book-author.txt" }
        #expect(root?.size == 5678)

        let decoded = entries.first { $0.relativePath.hasSuffix(".txt") && $0.relativePath != "AO3/ao3-book-author.txt" }
        #expect(decoded?.relativePath == "书名-作者.txt")
        #expect(decoded?.size == 1234)
    }

    @Test func emptyListingYieldsNoEntries() {
        let empty = """
        <?xml version="1.0" encoding="utf-8"?>
        <d:multistatus xmlns:d="DAV:">
          <d:response>
            <d:href>/yuedu/books/</d:href>
          </d:response>
        </d:multistatus>
        """
        let entries = WebDAVListingParser.parse(data: Data(empty.utf8), basePath: "/yuedu/books/")
        #expect(entries.isEmpty)
    }
}
