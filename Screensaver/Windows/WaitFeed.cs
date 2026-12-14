using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Net.Sockets;
using System.Security.Authentication;
using System.Security.Cryptography;
using System.Text.Json;
using System.Threading.Tasks;

namespace ParkWaitSaver
{
    internal sealed class FeedException : Exception
    {
        public FeedException(string message) : base(message) { }
    }

    internal sealed record Ride(string Name, int Minutes);

    internal sealed record ParkBoard(string Id, string Name, IReadOnlyList<Ride> Rides);

    internal sealed record FeedResult(IReadOnlyList<ParkBoard> Boards, DateTime UpdatedUtc, string? Credit);

    /// <summary>Gets live standby waits from the home server (pinned) or ThemeParks.wiki.</summary>
    internal sealed class WaitFeed : IDisposable
    {
        private static readonly string[] WikiNeedles = { "walt disney world", "disneyland resort", "universal orlando" };
        private const string WikiBase = "https://api.themeparks.wiki/v1/";

        private readonly ServerConfig? _server;
        private readonly HttpClient? _serverClient;
        private readonly HttpClient _publicClient;

        public WaitFeed(ServerConfig? server)
        {
            _server = server;
            _publicClient = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
            _publicClient.DefaultRequestHeaders.UserAgent.ParseAdd("ParkWait-Screensaver/1.0");
            _publicClient.DefaultRequestHeaders.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));

            if (server != null)
            {
                string pin = server.Pin;
                var handler = new HttpClientHandler
                {
                    ServerCertificateCustomValidationCallback = (request, cert, chain, errors) =>
                    {
                        if (cert == null) return false;
                        string hex = Convert.ToHexString(SHA256.HashData(cert.RawData)).ToLowerInvariant();
                        return hex == pin;
                    }
                };
                _serverClient = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(20) };
                _serverClient.DefaultRequestHeaders.UserAgent.ParseAdd("ParkWait-Screensaver/1.0");
                _serverClient.DefaultRequestHeaders.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));
                _serverClient.DefaultRequestHeaders.Authorization = new AuthenticationHeaderValue("Bearer", server.Token);
            }
        }

        public void Dispose()
        {
            _serverClient?.Dispose();
            _publicClient.Dispose();
        }

        public Task<FeedResult> FetchAsync()
        {
            if (_server != null && _serverClient != null) return FetchServerAsync(_server, _serverClient);
            return FetchWikiAsync();
        }

        private async Task<FeedResult> FetchServerAsync(ServerConfig server, HttpClient client)
        {
            const string source = "Your server";
            Uri parksUri = new Uri(server.BaseUri, "v1/parks");
            using JsonDocument parksDoc = await GetJsonAsync(client, parksUri, source, server.Host, pinned: true);

            var boards = new List<ParkBoard>();
            double newest = 0;
            Exception? firstError = null;

            if (!parksDoc.RootElement.TryGetProperty("parks", out JsonElement parks) || parks.ValueKind != JsonValueKind.Array)
                throw new FeedException(source + " sent data ParkWait couldn't read");

            foreach (JsonElement park in parks.EnumerateArray())
            {
                string? id = Str(park, "id");
                string? name = Str(park, "name");
                if (id == null || name == null) continue;
                try
                {
                    Uri liveUri = new Uri(server.BaseUri, "v1/parks/" + Uri.EscapeDataString(id) + "/live");
                    using JsonDocument live = await GetJsonAsync(client, liveUri, source, server.Host, pinned: true);
                    var rides = new List<Ride>();
                    if (live.RootElement.TryGetProperty("items", out JsonElement items) && items.ValueKind == JsonValueKind.Array)
                    {
                        foreach (JsonElement item in items.EnumerateArray())
                        {
                            if (Str(item, "type") != "ATTRACTION" || Str(item, "status") != "OPERATING") continue;
                            double? standby = Num(item, "standby");
                            string? rideName = Str(item, "name");
                            if (standby == null || rideName == null) continue;
                            rides.Add(new Ride(rideName, (int)Math.Round(standby.Value)));
                            double? ts = Num(item, "ts");
                            if (ts != null)
                            {
                                double secs = ts.Value > 1e12 ? ts.Value / 1000 : ts.Value;
                                if (secs > newest) newest = secs;
                            }
                        }
                    }
                    if (rides.Count > 0) boards.Add(new ParkBoard(id, name, Sorted(rides)));
                }
                catch (Exception e)
                {
                    firstError ??= e;
                }
            }

            if (boards.Count == 0 && firstError != null) throw firstError;
            DateTime updated = newest > 0 ? DateTimeOffset.FromUnixTimeMilliseconds((long)(newest * 1000)).UtcDateTime : DateTime.UtcNow;
            return new FeedResult(boards, updated, null);
        }

        private async Task<FeedResult> FetchWikiAsync()
        {
            const string source = "ThemeParks.wiki";
            const string host = "api.themeparks.wiki";
            using JsonDocument destDoc = await GetJsonAsync(_publicClient, new Uri(WikiBase + "destinations"), source, host, pinned: false);

            if (!destDoc.RootElement.TryGetProperty("destinations", out JsonElement dests) || dests.ValueKind != JsonValueKind.Array)
                throw new FeedException(source + " sent data ParkWait couldn't read");

            var parkList = new List<(string Id, string Name)>();
            foreach (JsonElement dest in dests.EnumerateArray())
            {
                string destName = (Str(dest, "name") ?? "").ToLowerInvariant();
                if (!WikiNeedles.Any(n => destName.Contains(n))) continue;
                if (!dest.TryGetProperty("parks", out JsonElement parks) || parks.ValueKind != JsonValueKind.Array) continue;
                var these = new List<(string Id, string Name)>();
                foreach (JsonElement park in parks.EnumerateArray())
                {
                    string? id = Str(park, "id");
                    string? name = Str(park, "name");
                    if (id != null && name != null) these.Add((id, name));
                }
                parkList.AddRange(these.OrderBy(p => p.Name, StringComparer.CurrentCulture));
            }

            var boards = new List<ParkBoard>();
            Exception? firstError = null;
            foreach (var park in parkList)
            {
                try
                {
                    Uri liveUri = new Uri(WikiBase + "entity/" + Uri.EscapeDataString(park.Id) + "/live");
                    using JsonDocument live = await GetJsonAsync(_publicClient, liveUri, source, host, pinned: false);
                    var rides = new List<Ride>();
                    if (live.RootElement.TryGetProperty("liveData", out JsonElement items) && items.ValueKind == JsonValueKind.Array)
                    {
                        foreach (JsonElement item in items.EnumerateArray())
                        {
                            if (Str(item, "entityType") != "ATTRACTION" || Str(item, "status") != "OPERATING") continue;
                            string? rideName = Str(item, "name");
                            if (rideName == null) continue;
                            if (!item.TryGetProperty("queue", out JsonElement queue) || queue.ValueKind != JsonValueKind.Object) continue;
                            if (!queue.TryGetProperty("STANDBY", out JsonElement standby) || standby.ValueKind != JsonValueKind.Object) continue;
                            double? wait = Num(standby, "waitTime");
                            if (wait == null) continue;
                            rides.Add(new Ride(rideName, (int)Math.Round(wait.Value)));
                        }
                    }
                    if (rides.Count > 0) boards.Add(new ParkBoard(park.Id, park.Name, Sorted(rides)));
                }
                catch (Exception e)
                {
                    firstError ??= e;
                }
            }

            if (boards.Count == 0 && firstError != null) throw firstError;
            return new FeedResult(boards, DateTime.UtcNow, "Data: ThemeParks.wiki");
        }

        private static List<Ride> Sorted(List<Ride> rides) =>
            rides.OrderBy(r => r.Minutes).ThenBy(r => r.Name, StringComparer.CurrentCulture).ToList();

        private static async Task<JsonDocument> GetJsonAsync(HttpClient client, Uri uri, string source, string host, bool pinned)
        {
            HttpResponseMessage response;
            try
            {
                response = await client.GetAsync(uri);
            }
            catch (TaskCanceledException)
            {
                throw new FeedException(source + " didn't answer in time");
            }
            catch (HttpRequestException e)
            {
                throw new FeedException(Describe(e, source, host, pinned));
            }

            using (response)
            {
                string body;
                try
                {
                    body = await response.Content.ReadAsStringAsync();
                }
                catch (Exception)
                {
                    throw new FeedException("No connection to " + source);
                }

                if (!response.IsSuccessStatusCode)
                {
                    string detail = "HTTP " + (int)response.StatusCode;
                    try
                    {
                        using JsonDocument err = JsonDocument.Parse(body);
                        if (err.RootElement.ValueKind == JsonValueKind.Object)
                        {
                            string? d = Str(err.RootElement, "detail");
                            if (!string.IsNullOrWhiteSpace(d)) detail = d;
                        }
                    }
                    catch (JsonException)
                    {
                    }
                    throw new FeedException(source + " said: " + detail);
                }

                try
                {
                    return JsonDocument.Parse(body);
                }
                catch (JsonException)
                {
                    throw new FeedException(source + " sent data ParkWait couldn't read");
                }
            }
        }

        private static string Describe(HttpRequestException e, string source, string host, bool pinned)
        {
            for (Exception? inner = e; inner != null; inner = inner.InnerException)
            {
                if (inner is AuthenticationException)
                {
                    return pinned ? "The server's certificate doesn't match the key" : "Secure connection to " + source + " failed";
                }
                if (inner is SocketException se)
                {
                    switch (se.SocketErrorCode)
                    {
                        case SocketError.HostNotFound:
                        case SocketError.NoData:
                        case SocketError.TryAgain:
                            return "Can't find " + host;
                        case SocketError.NetworkUnreachable:
                        case SocketError.NetworkDown:
                            return "No internet connection";
                        case SocketError.TimedOut:
                            return source + " didn't answer in time";
                        default:
                            return "Can't connect to " + host;
                    }
                }
            }
            return "No connection to " + source;
        }

        private static string? Str(JsonElement e, string name)
        {
            if (e.ValueKind != JsonValueKind.Object) return null;
            if (!e.TryGetProperty(name, out JsonElement v)) return null;
            return v.ValueKind switch
            {
                JsonValueKind.String => v.GetString(),
                JsonValueKind.Number => v.GetRawText(),
                _ => null,
            };
        }

        private static double? Num(JsonElement e, string name)
        {
            if (e.ValueKind != JsonValueKind.Object) return null;
            if (!e.TryGetProperty(name, out JsonElement v)) return null;
            if (v.ValueKind == JsonValueKind.Number && v.TryGetDouble(out double d)) return d;
            return null;
        }
    }
}
