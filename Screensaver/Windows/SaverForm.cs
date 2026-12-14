using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Text;
using System.Windows.Forms;

namespace ParkWaitSaver
{
    /// <summary>One full-screen window per monitor. Exits on any key, click or real mouse move.</summary>
    internal sealed class SaverForm : Form
    {
        private static readonly Color Background = Color.FromArgb(9, 10, 15);
        private static readonly Color TextColor = Color.White;
        private static readonly Color Dim = Color.FromArgb(140, 140, 140);
        private static readonly Color RowLine = Color.FromArgb(36, 36, 36);
        private const string FontName = "Segoe UI";

        private readonly SaverController _controller;
        private Point? _firstMouse;

        public SaverForm(SaverController controller, Rectangle bounds)
        {
            _controller = controller;
            FormBorderStyle = FormBorderStyle.None;
            StartPosition = FormStartPosition.Manual;
            Bounds = bounds;
            TopMost = true;
            ShowInTaskbar = false;
            BackColor = Background;
            KeyPreview = true;
            Text = "ParkWait";
            DoubleBuffered = true;
            SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.UserPaint |
                     ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
        }

        protected override void OnShown(EventArgs e)
        {
            base.OnShown(e);
            Cursor.Hide();
            Activate();
        }

        protected override void OnFormClosed(FormClosedEventArgs e)
        {
            Cursor.Show();
            base.OnFormClosed(e);
        }

        protected override void OnKeyDown(KeyEventArgs e)
        {
            base.OnKeyDown(e);
            Close();
        }

        protected override void OnMouseDown(MouseEventArgs e)
        {
            base.OnMouseDown(e);
            Close();
        }

        protected override void OnMouseMove(MouseEventArgs e)
        {
            base.OnMouseMove(e);
            Point p = e.Location;
            if (_firstMouse == null)
            {
                _firstMouse = p;
                return;
            }
            Point first = _firstMouse.Value;
            if (Math.Abs(p.X - first.X) > 8 || Math.Abs(p.Y - first.Y) > 8) Close();
        }

        protected override void OnPaint(PaintEventArgs e)
        {
            Graphics g = e.Graphics;
            g.Clear(Background);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            g.TextRenderingHint = TextRenderingHint.AntiAlias;

            float w = ClientSize.Width;
            float h = ClientSize.Height;
            float s = Math.Max(Math.Min(h / 1080f, w / 1920f), 0.1f);

            ParkBoard? current = _controller.Current;
            if (current == null)
            {
                string line = _controller.Problem ?? (_controller.Loading ? "Getting live waits" : "No rides are posting waits right now");
                using var font = new Font(FontName, 40f * s, FontStyle.Bold, GraphicsUnit.Pixel);
                using var brush = new SolidBrush(Dim);
                using var fmt = new StringFormat { Alignment = StringAlignment.Center, LineAlignment = StringAlignment.Center };
                g.DrawString(line, font, brush, new RectangleF(80 * s, 0, w - 160 * s, h), fmt);
                return;
            }

            ParkBoard? previous = _controller.Previous;
            if (previous != null)
            {
                double t = _controller.FadeProgress;
                DrawBoard(g, previous, s, w, h, (int)Math.Round(255 * (1 - t)));
                DrawBoard(g, current, s, w, h, (int)Math.Round(255 * t));
            }
            else
            {
                DrawBoard(g, current, s, w, h, 255);
            }

            DrawFooter(g, s, w, h);
        }

        private static Color WithAlpha(Color c, int alpha) => Color.FromArgb(Math.Clamp(alpha, 0, 255), c.R, c.G, c.B);

        private static Color PillColor(int minutes)
        {
            if (minutes < 20) return Color.FromArgb(52, 199, 89);
            if (minutes < 45) return Color.FromArgb(255, 214, 10);
            if (minutes < 75) return Color.FromArgb(255, 149, 0);
            return Color.FromArgb(255, 59, 48);
        }

        private static Color PillTextColor(int minutes) => minutes >= 75 ? Color.White : Color.FromArgb(13, 13, 13);

        private void DrawBoard(Graphics g, ParkBoard board, float s, float w, float h, int alpha)
        {
            if (alpha <= 0) return;
            float left = 90 * s;
            float right = w - 90 * s;
            float top = 70 * s;
            float rowHeight = 78 * s;

            using var titleFont = new Font(FontName, 76f * s, FontStyle.Bold, GraphicsUnit.Pixel);
            using var nameFont = new Font(FontName, 42f * s, FontStyle.Bold, GraphicsUnit.Pixel);
            using var pillFont = new Font(FontName, 36f * s, FontStyle.Bold, GraphicsUnit.Pixel);
            using var textBrush = new SolidBrush(WithAlpha(TextColor, alpha));
            using var linePen = new Pen(WithAlpha(RowLine, alpha), Math.Max(1f, 1.5f * s));
            using var oneLine = new StringFormat(StringFormatFlags.NoWrap)
            {
                Trimming = StringTrimming.EllipsisCharacter,
                LineAlignment = StringAlignment.Center,
            };
            using var centered = new StringFormat(StringFormatFlags.NoWrap)
            {
                Alignment = StringAlignment.Center,
                LineAlignment = StringAlignment.Center,
            };

            float titleHeight = titleFont.GetHeight(g);
            g.DrawString(board.Name, titleFont, textBrush, new RectangleF(left, top, right - left, titleHeight * 1.1f), oneLine);

            float y = top + titleHeight * 1.1f + 28 * s;
            float usable = h - 300 * s;
            int maxRows = Math.Max(1, (int)(usable / rowHeight));
            IReadOnlyList<Ride> rides = board.Rides;
            int count = Math.Min(maxRows, rides.Count);
            float footerTop = h - 90 * s;

            for (int i = 0; i < count; i++)
            {
                if (y + rowHeight > footerTop) break;
                Ride ride = rides[i];
                string label = ride.Minutes + " min";
                SizeF textSize = g.MeasureString(label, pillFont);
                float pillW = Math.Max(150 * s, textSize.Width) + 40 * s;
                float pillH = 56 * s;
                float pillX = right - pillW;
                float pillY = y + (rowHeight - pillH) / 2;

                g.DrawString(ride.Name, nameFont, textBrush,
                    new RectangleF(left, y, Math.Max(10, pillX - left - 24 * s), rowHeight), oneLine);

                using (GraphicsPath pill = RoundedRect(new RectangleF(pillX, pillY, pillW, pillH), pillH / 2))
                using (var pillBrush = new SolidBrush(WithAlpha(PillColor(ride.Minutes), alpha)))
                using (var pillTextBrush = new SolidBrush(WithAlpha(PillTextColor(ride.Minutes), alpha)))
                {
                    g.FillPath(pillBrush, pill);
                    g.DrawString(label, pillFont, pillTextBrush, new RectangleF(pillX, pillY, pillW, pillH), centered);
                }

                g.DrawLine(linePen, left, y + rowHeight, right, y + rowHeight);
                y += rowHeight;
            }
        }

        private void DrawFooter(Graphics g, float s, float w, float h)
        {
            var parts = new List<string>();
            if (_controller.UpdatedUtc is DateTime updated)
            {
                int minutes = (int)Math.Max(0, (DateTime.UtcNow - updated).TotalMinutes);
                parts.Add(minutes == 0 ? "Updated just now" : minutes == 1 ? "Updated 1 min ago" : "Updated " + minutes + " min ago");
            }
            if (_controller.Problem != null) parts.Add(_controller.Problem);
            if (_controller.Credit != null) parts.Add(_controller.Credit);
            if (parts.Count == 0) return;

            using var font = new Font(FontName, 22f * s, FontStyle.Regular, GraphicsUnit.Pixel);
            using var brush = new SolidBrush(Dim);
            using var fmt = new StringFormat(StringFormatFlags.NoWrap)
            {
                Alignment = StringAlignment.Center,
                LineAlignment = StringAlignment.Far,
                Trimming = StringTrimming.EllipsisCharacter,
            };
            g.DrawString(string.Join("  ·  ", parts), font, brush, new RectangleF(80 * s, 0, w - 160 * s, h - 36 * s), fmt);
        }

        private static GraphicsPath RoundedRect(RectangleF r, float radius)
        {
            float d = Math.Min(radius * 2, Math.Min(r.Width, r.Height));
            var path = new GraphicsPath();
            path.AddArc(r.X, r.Y, d, d, 180, 90);
            path.AddArc(r.Right - d, r.Y, d, d, 270, 90);
            path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            path.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }
    }
}
