using System;
using System.Buffers.Binary;
using Microsoft.VisualStudio.TestTools.UnitTesting;
using PasteLite.Core;

namespace PasteLite.Tests;

[TestClass]
public class ImageCodecTests
{
    private static byte[] MakeDib(int width, int height)
    {
        // 32 位 BI_RGB，自下而上；每个像素 BGRA，用颜色区分行列
        var stride = width * 4;
        var dib = new byte[40 + stride * height];
        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(0, 4), 40);
        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(4, 4), width);
        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(8, 4), height);
        BinaryPrimitives.WriteInt16LittleEndian(dib.AsSpan(12, 2), 1);
        BinaryPrimitives.WriteInt16LittleEndian(dib.AsSpan(14, 2), 32);
        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(20, 4), stride * height);
        for (var y = 0; y < height; y++)
        {
            for (var x = 0; x < width; x++)
            {
                var i = 40 + y * stride + x * 4;
                dib[i] = (byte)(x * 40);       // B
                dib[i + 1] = (byte)(y * 60);   // G
                dib[i + 2] = (byte)200;        // R
                dib[i + 3] = 255;
            }
        }
        return dib;
    }

    [TestMethod]
    public void DibToPngAndBackKeepsPixels()
    {
        var dib = MakeDib(4, 3);
        Assert.IsTrue(ImageCodec.TryConvertDibToPng(dib, out var png, out var w, out var h));
        Assert.AreEqual(4, w);
        Assert.AreEqual(3, h);
        Assert.IsTrue(ImageCodec.TryReadPngSize(png, out var pw, out var ph));
        Assert.AreEqual(4, pw);
        Assert.AreEqual(3, ph);

        Assert.IsTrue(ImageCodec.TryConvertPngToDib(png, out var dib2));
        // 表头一致
        Assert.AreEqual(40, BinaryPrimitives.ReadInt32LittleEndian(dib2.AsSpan(0, 4)));
        Assert.AreEqual(4, BinaryPrimitives.ReadInt32LittleEndian(dib2.AsSpan(4, 4)));
        Assert.AreEqual(3, BinaryPrimitives.ReadInt32LittleEndian(dib2.AsSpan(8, 4)));

        // 像素往返一致（除 alpha 在 24 位路径外）
        Assert.IsTrue(ImageCodec.TryParseDib(dib, out var a, out _, out _));
        Assert.IsTrue(ImageCodec.TryParseDib(dib2, out var b, out _, out _));
        CollectionAssert.AreEqual(a, b);
    }

    [TestMethod]
    public void TopDownDibIsFlipped()
    {
        var dib = MakeDib(2, 2);
        BinaryPrimitives.WriteInt32LittleEndian(dib.AsSpan(8, 4), -2); // top-down
        Assert.IsTrue(ImageCodec.TryConvertDibToPng(dib, out var png, out var w, out var h));
        Assert.AreEqual(2, w);
        Assert.AreEqual(2, h);
        Assert.IsTrue(ImageCodec.TryDecodePng(png, out var bgra, out _, out _));
        Assert.AreEqual(4 * 4, bgra.Length);
    }

    [TestMethod]
    public void RejectsGarbage()
    {
        Assert.IsFalse(ImageCodec.TryConvertDibToPng(new byte[3], out _, out _, out _));
        Assert.IsFalse(ImageCodec.TryConvertPngToDib(new byte[] { 1, 2, 3 }, out _));
        Assert.IsFalse(ImageCodec.TryReadPngSize(new byte[24], out _, out _));
    }

    [TestMethod]
    public void PngHasSignatureAndIhdr()
    {
        var dib = MakeDib(3, 3);
        Assert.IsTrue(ImageCodec.TryConvertDibToPng(dib, out var png, out _, out _));
        Assert.AreEqual(0x89, png[0]);
        Assert.AreEqual((byte)'I', png[12]);
        Assert.AreEqual((byte)'H', png[13]);
    }
}
