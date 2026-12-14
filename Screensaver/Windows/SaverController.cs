using System;
using System.Collections.Generic;

namespace ParkWaitSaver
{
    /// <summary>
    /// Holds the boards shared by every monitor, rotates them every 12 seconds with a fade,
    /// and refreshes the data every 5 minutes.
    /// </summary>
    internal sealed class SaverController : IDisposable
    {
        public const int RotateMs = 12_000;
        public const int RefreshMs = 5 * 60_000;
        public const double FadeMs = 1_200;

        private readonly WaitFeed? _feed;
        private readonly System.Windows.Forms.Timer _rotateTimer = new System.Windows.Forms.Timer();
        private readonly System.Windows.Forms.Timer _refreshTimer = new System.Windows.Forms.Timer();
        private readonly System.Windows.Forms.Timer _fadeTimer = new System.Windows.Forms.Timer();
        private readonly System.Windows.Forms.Timer _clockTimer = new System.Windows.Forms.Timer();
        private List<SaverForm> _forms = new List<SaverForm>();
        private bool _refreshing;
        private DateTime _fadeStart = DateTime.MinValue;

        public IReadOnlyList<ParkBoard> Boards { get; private set; } = Array.Empty<ParkBoard>();
        public int Index { get; private set; }
        public int PreviousIndex { get; private set; } = -1;
        public DateTime? UpdatedUtc { get; private set; }
        public string? Credit { get; private set; }
        public string? Problem { get; private set; }
        public bool Loading { get; private set; } = true;

        public SaverController(SaverOptions options)
        {
            try
            {
                ServerConfig? server = ServerConfig.Parse(options.Address, options.Key);
                _feed = new WaitFeed(server);
            }
            catch (FeedException e)
            {
                _feed = null;
                Problem = e.Message;
                Loading = false;
            }

            _rotateTimer.Interval = RotateMs;
            _rotateTimer.Tick += (_, _) => Advance();
            _refreshTimer.Interval = RefreshMs;
            _refreshTimer.Tick += async (_, _) => await RefreshAsync();
            _fadeTimer.Interval = 33;
            _fadeTimer.Tick += (_, _) =>
            {
                if (FadeProgress >= 1.0)
                {
                    _fadeTimer.Stop();
                    PreviousIndex = -1;
                }
                InvalidateAll();
            };
            _clockTimer.Interval = 30_000;
            _clockTimer.Tick += (_, _) => InvalidateAll();
        }

        public ParkBoard? Current => Boards.Count == 0 ? null : Boards[Index % Boards.Count];

        public ParkBoard? Previous =>
            PreviousIndex >= 0 && PreviousIndex < Boards.Count && FadeProgress < 1.0 ? Boards[PreviousIndex] : null;

        /// <summary>0 at the start of a fade, 1 when it is done.</summary>
        public double FadeProgress
        {
            get
            {
                double t = (DateTime.UtcNow - _fadeStart).TotalMilliseconds / FadeMs;
                return t < 0 ? 0 : (t > 1 ? 1 : t);
            }
        }

        public void AttachForms(List<SaverForm> forms) => _forms = forms;

        public async void Start()
        {
            _rotateTimer.Start();
            _clockTimer.Start();
            if (_feed == null) return;
            _refreshTimer.Start();
            await RefreshAsync();
        }

        private async System.Threading.Tasks.Task RefreshAsync()
        {
            if (_feed == null || _refreshing) return;
            _refreshing = true;
            try
            {
                FeedResult result = await _feed.FetchAsync();
                string? currentId = Current?.Id;
                Boards = result.Boards;
                int keep = -1;
                for (int i = 0; i < Boards.Count; i++)
                {
                    if (Boards[i].Id == currentId) { keep = i; break; }
                }
                Index = keep >= 0 ? keep : 0;
                PreviousIndex = -1;
                UpdatedUtc = result.UpdatedUtc;
                Credit = result.Credit;
                Problem = Boards.Count == 0 ? "No rides are posting waits right now" : null;
            }
            catch (FeedException e)
            {
                Problem = e.Message;
            }
            catch (Exception)
            {
                Problem = "Couldn't get waits";
            }
            finally
            {
                _refreshing = false;
                Loading = false;
                InvalidateAll();
            }
        }

        private void Advance()
        {
            if (Boards.Count > 1)
            {
                PreviousIndex = Index % Boards.Count;
                Index = (Index + 1) % Boards.Count;
                _fadeStart = DateTime.UtcNow;
                _fadeTimer.Start();
            }
            InvalidateAll();
        }

        private void InvalidateAll()
        {
            foreach (SaverForm f in _forms)
            {
                if (!f.IsDisposed) f.Invalidate();
            }
        }

        public void Dispose()
        {
            _rotateTimer.Dispose();
            _refreshTimer.Dispose();
            _fadeTimer.Dispose();
            _clockTimer.Dispose();
            _feed?.Dispose();
        }
    }
}
