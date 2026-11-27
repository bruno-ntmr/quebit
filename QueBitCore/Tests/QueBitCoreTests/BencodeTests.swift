import Foundation
import CryptoKit
import Testing
@testable import QueBitCore

@Suite struct BencodeTests {
    private func bstr(_ s: String) -> String { "\(s.utf8.count):\(s)" }

    @Test func parsesPrimitives() throws {
        let (v, _) = try BencodeParser.parse(Data("d3:agei42e4:listl1:ai-7ee4:name4:spame".utf8))
        #expect(v["age"]?.integer == 42)
        #expect(v["name"]?.string == "spam")
        #expect(v["list"]?.list?.count == 2)
        #expect(v["list"]?.list?[1].integer == -7)
    }

    @Test func rejectsGarbage() {
        #expect(throws: BencodeError.self) { try BencodeParser.parse(Data("d3:age".utf8)) }
        #expect(throws: BencodeError.self) { try BencodeParser.parse(Data("i12".utf8)) }
        #expect(throws: BencodeError.trailingData) { try BencodeParser.parse(Data("i1ei2e".utf8)) }
        #expect(throws: BencodeError.self) { try BencodeParser.parse(Data("x".utf8)) }
    }

    @Test func multiFileTorrent() throws {
        let info = "d5:filesl"
            + "d6:lengthi5000e4:pathl" + bstr("disc.iso") + "ee"
            + "d4:attr1:p6:lengthi12e4:pathl" + bstr(".pad") + bstr("12") + "ee"
            + "d6:lengthi300e4:pathl" + bstr("extras") + bstr("Обои.zip") + "ee"
            + "e4:name" + bstr("ubuntu-26.04") + "12:piece lengthi16384e6:pieces0:7:privatei1ee"
        let torrent = "d8:announce" + bstr("udp://t1") + "13:announce-listll" + bstr("udp://t1") + "el" + bstr("udp://t2") + "ee"
            + "7:comment" + bstr("hello") + "4:info" + info + "e"
        let meta = try TorrentMetainfo(data: Data(torrent.utf8))

        #expect(meta.name == "ubuntu-26.04")
        #expect(meta.files.map(\.path) == ["disc.iso", "extras/Обои.zip"], "padding files are skipped")
        #expect(meta.files.map(\.index) == [0, 1])
        #expect(meta.totalSize == 5300)
        #expect(meta.isPrivate)
        #expect(meta.isMultiFile)
        #expect(meta.trackers == ["udp://t1", "udp://t2"])
        #expect(meta.comment == "hello")

        let expected = Insecure.SHA1.hash(data: Data(info.utf8)).map { String(format: "%02x", $0) }.joined()
        #expect(meta.infoHashV1 == expected)
    }

    @Test func singleFileTorrent() throws {
        let info = "d6:lengthi1024e4:name" + bstr("debian.iso") + "12:piece lengthi16384e6:pieces0:e"
        let meta = try TorrentMetainfo(data: Data(("d4:info" + info + "e").utf8))
        #expect(meta.files.count == 1)
        #expect(meta.files[0].path == "debian.iso")
        #expect(!meta.isMultiFile)
        #expect(meta.trackers.isEmpty)
    }
}
