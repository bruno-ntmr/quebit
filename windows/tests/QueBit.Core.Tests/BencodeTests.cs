using System.Security.Cryptography;
using System.Text;

namespace QueBit.Core.Tests;

public class BencodeTests
{
    private static string B(string s) => $"{Encoding.UTF8.GetByteCount(s)}:{s}";
    private static byte[] U(string s) => Encoding.UTF8.GetBytes(s);

    [Fact]
    public void ParsesPrimitives()
    {
        var (v, _) = BencodeParser.Parse(U("d3:agei42e4:listl1:ai-7ee4:name4:spame"));
        Assert.Equal(42, v["age"]?.Integer);
        Assert.Equal("spam", v["name"]?.String);
        Assert.Equal(2, v["list"]?.List?.Count);
        Assert.Equal(-7, v["list"]?.List?[1].Integer);
    }

    [Fact]
    public void RejectsGarbage()
    {
        Assert.Throws<BencodeException>(() => BencodeParser.Parse(U("d3:age")));
        Assert.Throws<BencodeException>(() => BencodeParser.Parse(U("i12")));
        Assert.Equal(BencodeError.TrailingData, Assert.Throws<BencodeException>(() => BencodeParser.Parse(U("i1ei2e"))).Error);
        Assert.Throws<BencodeException>(() => BencodeParser.Parse(U("x")));
        Assert.Equal(BencodeError.TooDeep, Assert.Throws<BencodeException>(() => BencodeParser.Parse(U(new string('l', 100)))).Error);
    }

    [Fact]
    public void MultiFileTorrent()
    {
        var info = "d5:filesl"
            + "d6:lengthi5000e4:pathl" + B("disc.iso") + "ee"
            + "d4:attr1:p6:lengthi12e4:pathl" + B(".pad") + B("12") + "ee"
            + "d6:lengthi300e4:pathl" + B("extras") + B("Обои.zip") + "ee"
            + "e4:name" + B("ubuntu-26.04") + "12:piece lengthi16384e6:pieces0:7:privatei1ee";
        var torrent = "d8:announce" + B("udp://t1") + "13:announce-listll" + B("udp://t1") + "el" + B("udp://t2") + "ee"
            + "7:comment" + B("hello") + "4:info" + info + "e";
        var meta = new TorrentMetainfo(U(torrent));

        Assert.Equal("ubuntu-26.04", meta.Name);
        Assert.Equal(["disc.iso", "extras/Обои.zip"], meta.Files.Select(f => f.Path)); // padding files are skipped
        Assert.Equal([0, 1], meta.Files.Select(f => f.Index));
        Assert.Equal(5300, meta.TotalSize);
        Assert.True(meta.IsPrivate);
        Assert.True(meta.IsMultiFile);
        Assert.Equal(["udp://t1", "udp://t2"], meta.Trackers);
        Assert.Equal("hello", meta.Comment);
        Assert.Equal(Convert.ToHexStringLower(SHA1.HashData(U(info))), meta.InfoHashV1);
    }

    [Fact]
    public void SingleFileTorrent()
    {
        var info = "d6:lengthi1024e4:name" + B("debian.iso") + "12:piece lengthi16384e6:pieces0:e";
        var meta = new TorrentMetainfo(U("d4:info" + info + "e"));
        Assert.Single(meta.Files);
        Assert.Equal("debian.iso", meta.Files[0].Path);
        Assert.False(meta.IsMultiFile);
        Assert.Empty(meta.Trackers);
    }
}
