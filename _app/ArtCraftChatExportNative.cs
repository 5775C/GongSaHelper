using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Printing;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using Microsoft.Win32;

public sealed class ArtCraftNativeChatPdf
{
    private const string Printer = "Microsoft Print to PDF";
    public static bool Available()
    {
        using (var k = Registry.LocalMachine.OpenSubKey(@"SYSTEM\CurrentControlSet\Control\Print\Printers\" + Printer, false))
        {
            if (k == null || !String.Equals(k.GetValue("Printer Driver") as string, "Microsoft Print To PDF", StringComparison.OrdinalIgnoreCase)
                || !String.Equals(k.GetValue("Port") as string, "PORTPROMPT:", StringComparison.OrdinalIgnoreCase))
                return false;
        }
        var cfg = new PrinterSettings { PrinterName = Printer };
        return cfg.IsValid;
    }
    private sealed class Line
    {
        public string Text;
        public byte Kind;
        public Line(string value, byte kind) { Text = value; Kind = kind; }
    }
    private static List<Line> MakeLines(string[] headings, string[] texts)
    {
        var lines = new List<Line>(); lines.Add(new Line("대화 기록", 2));
        for (int i = 0; i < headings.Length; i++)
        {
            lines.Add(new Line(headings[i], 1));
            foreach (string text in (texts[i] ?? "").Replace("\r\n","\n").Replace('\r','\n').Split('\n'))
                lines.Add(new Line(text.Replace("\t","    "), 0));
        }
        return lines;
    }
    private static bool StripDriverAuthor(string path)
    {
        // Microsoft Print to PDF emits its Info dictionary uncompressed near the trailer.
        // Blank the entire Author field without changing PDF object/xref offsets.
        using (var f = new FileStream(path, FileMode.Open, FileAccess.ReadWrite, FileShare.None))
        {
            int n = (int)Math.Min(f.Length, 1024 * 1024);
            var bytes = new byte[n];
            long start = f.Length - n;
            f.Position = start;
            int got = 0, read;
            while (got < n && (read = f.Read(bytes, got, n-got)) > 0) got += read;
            if (got != n) return false;
            var enc = Encoding.GetEncoding(28591);
            string tail = enc.GetString(bytes);
            int author = tail.LastIndexOf("\n/Author", StringComparison.Ordinal);
            if (author < 0) return !tail.Contains("/Author") && !tail.Contains("/Metadata");
            int end = tail.IndexOf('\n', author + 1);
            if (end < 0 || end - author > 4096) return false;
            string field = tail.Substring(author+1,end-author-1).TrimEnd('\r');
            if (!Regex.IsMatch(field, @"^/Author[ \t]+(?:\((?:\\.|[^\\()])*\)|<[0-9A-Fa-f\s]+>)[ \t]*$")) return false;
            var blank = new byte[field.Length];
            for (int i=0;i<blank.Length;i++) blank[i] = (byte)' ';
            f.Position = start + author + 1;
            f.Write(blank, 0, blank.Length);
            return true;
        }
    }
    public static string Write(string[] headings, string[] text, string output)
    {
        try
        {
            if (headings.Length != text.Length || !Path.IsPathRooted(output) || File.Exists(output) || !Available())
                return "unavailable";
            var lines = MakeLines(headings, text);
            using (var doc = new PrintDocument())
            using (var title = new Font("Malgun Gothic", 21, FontStyle.Bold))
            using (var heading = new Font("Malgun Gothic", 12, FontStyle.Bold))
            using (var body = new Font("Malgun Gothic", 10))
            using (var blue = new SolidBrush(Color.FromArgb(21, 77, 137)))
            using (var format = (StringFormat)StringFormat.GenericTypographic.Clone())
            {
                format.FormatFlags |= StringFormatFlags.NoWrap | StringFormatFlags.MeasureTrailingSpaces;
                doc.DocumentName = "ArtCraft Chat Export";
                doc.PrintController = new StandardPrintController();
                doc.PrinterSettings.PrinterName = Printer;
                doc.PrinterSettings.PrintToFile = true;
                doc.PrinterSettings.PrintFileName = output;
                doc.DefaultPageSettings.Margins = new Margins(60, 60, 60, 60);
                foreach (PaperSize size in doc.PrinterSettings.PaperSizes)
                    if (size.RawKind == (int)PaperKind.A4) { doc.DefaultPageSettings.PaperSize = size; break; }
                int line = 0, index = 0;
                doc.PrintPage += (sender, e) =>
                {
                    var bounds = e.MarginBounds;
                    float y = bounds.Top;
                    while (line < lines.Count)
                    {
                        var row = lines[line];
                        Font font = row.Kind == 2 ? title : row.Kind == 1 ? heading : body;
                        float step = Math.Max(font.GetHeight(e.Graphics) * 1.32f, 17);
                        if (y + step > bounds.Bottom) break;
                        if (row.Kind != 0 && index == 0 && y != bounds.Top)
                        {
                            if (y + step * 2 > bounds.Bottom) break;
                            y += step / 3;
                        }
                        string source = row.Text;
                        if (index < source.Length)
                        {
                            int max = Math.Min(1000, source.Length - index);
                            // Use measured prefixes so scripts and Korean glyphs wrap at the true width.
                            int lo = 1, hi = max;
                            while (lo < hi)
                            {
                                int mid = (lo + hi + 1) / 2;
                                if (e.Graphics.MeasureString(source.Substring(index, mid), font, PointF.Empty, format).Width <= bounds.Width) lo = mid;
                                else hi = mid - 1;
                            }
                            int length = lo;
                            if (index + length < source.Length && Char.IsHighSurrogate(source[index+length-1])) length = Math.Min(max, length > 1 ? length - 1 : 2);
                            e.Graphics.DrawString(source.Substring(index, length), font, row.Kind == 0 ? Brushes.Black : blue, new PointF(bounds.Left, y), format);
                            index += length;
                        }
                        y += step;
                        if (index >= source.Length) { line++; index = 0; }
                    }
                    e.HasMorePages = line < lines.Count;
                };
                doc.Print();
                if (!File.Exists(output) || !StripDriverAuthor(output)) return "render_failed";
                return "ok";
            }
        }
        catch { return "render_failed"; }
    }
}
