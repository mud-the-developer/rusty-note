# Run: powershell -NoProfile -File .\scripts\refine-icon.ps1
# Draw the folded note directly at each size into target/icon-assets.
$ErrorActionPreference='Stop'
$root=(Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$out=Join-Path $root 'target/icon-assets'
New-Item -ItemType Directory -Force $out | Out-Null
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
public static class RustyIcon {
    static Color Rgb(int rgb) { return Color.FromArgb(255, rgb >> 16 & 255, rgb >> 8 & 255, rgb & 255); }
    // A 32-unit drawing grid keeps the tiny tray versions optically aligned.
    static void Draw(Graphics g, int size) {
        bool tray=size<=24;
        float fold=tray?19:20, foldBase=2+(28-fold);
        g.Clear(Color.Transparent);
        g.ScaleTransform(size/32f,size/32f);
        g.SmoothingMode=SmoothingMode.AntiAlias;
        g.PixelOffsetMode=PixelOffsetMode.Half;
        using (var page=new GraphicsPath())
        using (var flap=new GraphicsPath())
        using (var ribbon=new GraphicsPath())
        using (var ink=new SolidBrush(Rgb(0x342e29)))
        using (var paper=new SolidBrush(Rgb(0xffefd7)))
        using (var reverse=new SolidBrush(Rgb(0xc7b59c)))
        using (var copper=new SolidBrush(Rgb(0xbc623a)))
        using (var outline=new Pen(ink,tray?1.8f:1.25f)) {
            page.AddLine(7,2,fold,2);
            page.AddLine(fold,2,28,foldBase);
            page.AddLine(28,foldBase,28,27);
            page.AddBezier(28,27,28,29,27,30,25,30);
            page.AddLine(25,30,7,30);
            page.AddBezier(7,30,5,30,4,29,4,27);
            page.AddLine(4,27,4,5);
            page.AddBezier(4,5,4,3,5,2,7,2);
            page.CloseFigure();
            g.FillPath(paper,page);

            // The binding ends in a dovetail, rather than a decorative stripe.
            ribbon.AddPolygon(new[]{new PointF(7,2),new PointF(12,2),
                new PointF(12,14),new PointF(9.5f,12),new PointF(7,14)});
            g.FillPath(copper,ribbon);
            flap.AddLine(fold,2,28,foldBase);
            flap.AddLine(28,foldBase,fold+2,foldBase);
            flap.AddBezier(fold+2,foldBase,fold+.7f,foldBase,fold,foldBase-.7f,fold,foldBase-2);
            flap.CloseFigure();
            g.FillPath(reverse,flap);
            outline.LineJoin=LineJoin.Round;
            g.DrawPath(outline,page);
            g.FillRectangle(ink,8,18,16,tray?3:2);
            g.FillRectangle(ink,8,tray?24:23,tray?10:11,2);
        }
    }
    public static void Build(string output) {
        using (var master=new Bitmap(1024,1024,PixelFormat.Format32bppArgb)) {
            using (var g=Graphics.FromImage(master)) Draw(g,master.Width);
            master.Save(Path.Combine(output,"rusty-note.png"),ImageFormat.Png);
            int[] sizes={16,20,24,32,48,64,128,256}; var frames=new List<byte[]>();
            using (var sheet=new Bitmap(720,300,PixelFormat.Format32bppArgb)) using (var preview=Graphics.FromImage(sheet)) {
                preview.Clear(Rgb(0xfbf6ef));
                using (var dark=new SolidBrush(Rgb(0x191716))) preview.FillRectangle(dark,0,150,720,150);
                int px=16;
                foreach (int size in sizes) {
                    using (var frame=new Bitmap(size,size,PixelFormat.Format32bppArgb)) {
                        using (var g=Graphics.FromImage(frame)) Draw(g,size);
                        if (frame.GetPixel(0,0).A!=0 || frame.GetPixel(size/2,size/2).A!=255)
                            throw new Exception("Expected transparent corners and opaque paper");
                        using (var stream=new MemoryStream()) { frame.Save(stream,ImageFormat.Png); frames.Add(stream.ToArray()); }
                        int shown=Math.Min(size,128);
                        preview.DrawImage(frame,px,12,shown,shown); preview.DrawImage(frame,px,162,shown,shown);
                        px+=shown+16;
                    }
                }
                sheet.Save(Path.Combine(output,"sizes-light-dark.png"),ImageFormat.Png);
            }
            using (var writer=new BinaryWriter(File.Create(Path.Combine(output,"rusty-note.ico")))) {
                writer.Write((ushort)0); writer.Write((ushort)1); writer.Write((ushort)sizes.Length);
                int offset=6+16*sizes.Length;
                for (int i=0; i<sizes.Length; i++) {
                    writer.Write((byte)(sizes[i]==256?0:sizes[i])); writer.Write((byte)(sizes[i]==256?0:sizes[i]));
                    writer.Write((byte)0); writer.Write((byte)0); writer.Write((ushort)1); writer.Write((ushort)32);
                    writer.Write(frames[i].Length); writer.Write(offset); offset+=frames[i].Length;
                }
                foreach (byte[] frame in frames) writer.Write(frame);
            }
        }
        using (var check=new Icon(Path.Combine(output,"rusty-note.ico"),32,32)) {
            if (check.Width!=32 || check.Height!=32) throw new Exception("ICO decoding self-check failed");
        }
        Console.WriteLine("Rendered folded note and eight transparent ICO sizes (16-256).");
    }
}
'@
[RustyIcon]::Build($out)
Write-Output "Icon assets and size preview: $out"
