using System;
using System.Buffers.Binary;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Text;

namespace PasteLite.Core;

/// <summary>
/// 最小的 DIB ↔ PNG 互转，纯托管实现，不依赖 System.Drawing。
/// Windows 的剪贴板图片是 CF_DIB（BMP 去掉文件头），而预览、附件落盘用 PNG。
/// </summary>
public static class ImageCodec
{
    /// <summary>把 CF_DIB 转成 PNG；不认识的 DIB 格式返回 false。</summary>
    public static bool TryConvertDibToPng(byte[] dib, out byte[] png, out int width, out int height)
    {
        png = Array.Empty<byte>();
        width = height = 0;
        if (!TryParseDib(dib, out var bgra, out width, out height)) return false;
        png = EncodePng(bgra, width, height);
        return true;
    }

    /// <summary>解析 CF_DIB：支持 BITMAPINFOHEADER + 24/32 位 BI_RGB。</summary>
    public static bool TryParseDib(byte[] dib, out byte[] bgra, out int width, out int height)
    {
        bgra = Array.Empty<byte>();
        width = height = 0;
        if (dib.Length < 40) return false;

        var headerSize = BinaryPrimitives.ReadInt32LittleEndian(dib.AsSpan(0, 4));
        if (headerSize < 40 || headerSize > dib.Length) return false;
        width = BinaryPrimitives.ReadInt32LittleEndian(dib.AsSpan(4, 4));
        height = BinaryPrimitives.ReadInt32LittleEndian(dib.AsSpan(8, 4));
        var planes = BinaryPrimitives.ReadInt16LittleEndian(dib.AsSpan(12, 2));
        var bitCount = BinaryPrimitives.ReadInt16LittleEndian(dib.AsSpan(14, 2));
        var compression = BinaryPrimitives.ReadInt32LittleEndian(dib.AsSpan(16, 4));

        if (planes != 1 || (bitCount != 24 && bitCount != 32) || compression != 0) return false;
        var topDown = height < 0;
        var absHeight = Math.Abs(height);
        if (width <= 0 || absHeight <= 0) return false;
        if (width > 20000 || absHeight > 20000) return false;

        var stride = ((width * bitCount + 31) / 32) * 4;
        var pixelOffset = headerSize + (bitCount == 32 ? 0 : 0);
        var required = pixelOffset + stride * absHeight;
        if (dib.Length < required) return false;

        height = absHeight;
        bgra = new byte[width * absHeight * 4];
        for (var y = 0; y < absHeight; y++)
        {
            var sourceRow = topDown ? y : absHeight - 1 - y;
            var sourceStart = pixelOffset + sourceRow * stride;
            var targetStart = y * width * 4;
            for (var x = 0; x < width; x++)
            {
                var s = sourceStart + x * (bitCount / 8);
                var t = targetStart + x * 4;
                bgra[t + 0] = dib[s + 0];
                bgra[t + 1] = dib[s + 1];
                bgra[t + 2] = dib[s + 2];
                bgra[t + 3] = bitCount == 32 ? dib[s + 3] : (byte)255;
            }
        }
        return true;
    }

    /// <summary>从 PNG 字节里读尺寸，不解码像素。</summary>
    public static bool TryReadPngSize(byte[] png, out int width, out int height)
    {
        width = height = 0;
        if (png.Length < 24) return false;
        if (png[0] != 0x89 || png[1] != 0x50 || png[2] != 0x4E || png[3] != 0x47) return false;
        width = (int)BinaryPrimitives.ReadUInt32BigEndian(png.AsSpan(16, 4));
        height = (int)BinaryPrimitives.ReadUInt32BigEndian(png.AsSpan(20, 4));
        return width > 0 && height > 0;
    }

    /// <summary>把 PNG 编码成 CF_DIB（32 位 BI_RGB，自下而上），写回剪贴板时用。</summary>
    public static bool TryConvertPngToDib(byte[] png, out byte[] dib)
    {
        dib = Array.Empty<byte>();
        if (!TryDecodePng(png, out var bgra, out var width, out var height)) return false;
        var stride = width * 4;
        var headerSize = 40;
        var imageSize = stride * height;
        dib = new byte[headerSize + imageSize];

        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(0, 4), headerSize);
        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(4, 4), width);
        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(8, 4), height);
        BinaryPrimitives.WriteInt16LittleEndian(dib.AsSpan(12, 2), 1);
        BinaryPrimitives.WriteInt16LittleEndian(dib.AsSpan(14, 2), 32);
        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(16, 4), 0);
        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(20, 4), imageSize);
        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(24, 4), 2835);
        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(28, 4), 2835);
        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(32, 4), 0);
        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(36, 4), 0);

        for (var y = 0; y < height; y++)
        {
            var source = (height - 1 - y) * width * 4;
            Buffer.BlockCopy(bgra, source, dib, headerSize + y * stride, stride);
        }
        return true;
    }

    // MARK: - PNG 编码

    public static byte[] EncodePng(byte[] bgra, int width, int height)
    {
        var raw = new byte[(width * 4 + 1) * height];
        for (var y = 0; y < height; y++)
        {
            var rowStart = y * (width * 4 + 1);
            raw[rowStart] = 0; // filter: none
            for (var x = 0; x < width; x++)
            {
                var s = (y * width + x) * 4;
                var t = rowStart + 1 + x * 4;
                raw[t + 0] = bgra[s + 2];
                raw[t + 1] = bgra[s + 1];
                raw[t + 2] = bgra[s + 0];
                raw[t + 3] = bgra[s + 3];
            }
        }

        using var compressed = new MemoryStream();
        using (var zlib = new ZLibStream(compressed, CompressionLevel.Optimal, leaveOpen: true))
            zlib.Write(raw, 0, raw.Length);

        using var output = new MemoryStream();
        output.Write(new byte[] { 0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A });

        var ihdr = new byte[13];
        BinaryPrimitives.WriteUInt32BigEndian(ihdr.AsSpan(0, 4), (uint)width);
        BinaryPrimitives.WriteUInt32BigEndian(ihdr.AsSpan(4, 4), (uint)height);
        ihdr[8] = 8;   // bit depth
        ihdr[9] = 6;   // color type RGBA
        ihdr[10] = 0;  // compression
        ihdr[11] = 0;  // filter
        ihdr[12] = 0;  // interlace
        WriteChunk(output, "IHDR", ihdr);
        WriteChunk(output, "IDAT", compressed.ToArray());
        WriteChunk(output, "IEND", Array.Empty<byte>());
        return output.ToArray();
    }

    private static void WriteChunk(Stream stream, string type, byte[] data)
    {
        var length = new byte[4];
        BinaryPrimitives.WriteUInt32BigEndian(length, (uint)data.Length);
        stream.Write(length);
        var typeBytes = Encoding.ASCII.GetBytes(type);
        stream.Write(typeBytes);
        stream.Write(data);
        var crcInput = new byte[typeBytes.Length + data.Length];
        typeBytes.CopyTo(crcInput, 0);
        data.CopyTo(crcInput, typeBytes.Length);
        var crc = new byte[4];
        BinaryPrimitives.WriteUInt32BigEndian(crc, Crc32(crcInput));
        stream.Write(crc);
    }

    private static uint Crc32(ReadOnlySpan<byte> data)
    {
        var table = CrcTable.Value;
        var crc = 0xFFFFFFFFu;
        foreach (var b in data) crc = table[(crc ^ b) & 0xFF] ^ (crc >> 8);
        return crc ^ 0xFFFFFFFFu;
    }

    private static readonly Lazy<uint[]> CrcTable = new(() =>
    {
        var table = new uint[256];
        for (uint i = 0; i < 256; i++)
        {
            var c = i;
            for (var k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1;
            table[i] = c;
        }
        return table;
    });

    // MARK: - PNG 解码（只支持 8 位、非隔行、RGBA / RGB）

    public static bool TryDecodePng(byte[] png, out byte[] bgra, out int width, out int height)
    {
        bgra = Array.Empty<byte>();
        width = height = 0;
        if (!TryReadPngSize(png, out width, out height)) return false;

        var offset = 8;
        var idat = new List<byte>();
        var bitDepth = 8;
        var colorType = 6;
        while (offset + 8 <= png.Length)
        {
            var length = (int)BinaryPrimitives.ReadUInt32BigEndian(png.AsSpan(offset, 4));
            var type = Encoding.ASCII.GetString(png, offset + 4, 4);
            var dataStart = offset + 8;
            if (dataStart + length > png.Length) return false;
            switch (type)
            {
                case "IHDR":
                    bitDepth = png[dataStart + 8];
                    colorType = png[dataStart + 9];
                    if (png[dataStart + 12] != 0) return false; // 隔行不支持
                    if (bitDepth != 8 || (colorType != 6 && colorType != 2)) return false;
                    break;
                case "IDAT":
                    idat.AddRange(png.AsSpan(dataStart, length).ToArray());
                    break;
                case "IEND":
                    offset = png.Length;
                    break;
            }
            offset = dataStart + length + 4;
        }
        if (idat.Count == 0) return false;

        var channels = colorType == 6 ? 4 : 3;
        var stride = width * channels;
        var expected = (stride + 1) * height;
        var inflated = new byte[expected];
        try
        {
            using var input = new MemoryStream(idat.ToArray());
            using var zlib = new ZLibStream(input, CompressionMode.Decompress);
            var read = 0;
            while (read < expected)
            {
                var got = zlib.Read(inflated, read, expected - read);
                if (got <= 0) break;
                read += got;
            }
            if (read < expected) return false;
        }
        catch { return false; }

        // 反滤波
        var pixels = new byte[stride * height];
        for (var y = 0; y < height; y++)
        {
            var filter = inflated[y * (stride + 1)];
            var rowStart = y * (stride + 1) + 1;
            for (var x = 0; x < stride; x++)
            {
                var raw = inflated[rowStart + x];
                var left = x >= channels ? pixels[y * stride + x - channels] : 0;
                var up = y > 0 ? pixels[(y - 1) * stride + x] : 0;
                var upLeft = y > 0 && x >= channels ? pixels[(y - 1) * stride + x - channels] : 0;
                var value = filter switch
                {
                    0 => raw,
                    1 => (byte)(raw + left),
                    2 => (byte)(raw + up),
                    3 => (byte)(raw + (left + up) / 2),
                    4 => (byte)(raw + Paeth(left, up, upLeft)),
                    _ => raw
                };
                pixels[y * stride + x] = value;
            }
        }

        bgra = new byte[width * height * 4];
        for (var i = 0; i < width * height; i++)
        {
            var s = i * channels;
            var t = i * 4;
            bgra[t + 0] = pixels[s + 2];
            bgra[t + 1] = pixels[s + 1];
            bgra[t + 2] = pixels[s + 0];
            bgra[t + 3] = channels == 4 ? pixels[s + 3] : (byte)255;
        }
        return true;
    }

    private static int Paeth(int a, int b, int c)
    {
        var p = a + b - c;
        var pa = Math.Abs(p - a);
        var pb = Math.Abs(p - b);
        var pc = Math.Abs(p - c);
        if (pa <= pb && pa <= pc) return a;
        return pb <= pc ? b : c;
    }
}
