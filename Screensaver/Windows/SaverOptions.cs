using System;
using System.IO;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace ParkWaitSaver
{
    /// <summary>Options saved to %APPDATA%\ParkWait\saver.json. The key is protected with DPAPI for this user.</summary>
    internal sealed class SaverOptions
    {
        public string Address { get; set; } = "";
        public string Key { get; set; } = "";

        private sealed class StoredOptions
        {
            public string Address { get; set; } = "";
            public string ProtectedKey { get; set; } = "";
        }

        private static string FolderPath =>
            Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "ParkWait");

        private static string FilePath => Path.Combine(FolderPath, "saver.json");

        public static SaverOptions Load()
        {
            var options = new SaverOptions();
            try
            {
                if (!File.Exists(FilePath)) return options;
                var stored = JsonSerializer.Deserialize<StoredOptions>(File.ReadAllText(FilePath));
                if (stored == null) return options;
                options.Address = stored.Address ?? "";
                if (!string.IsNullOrEmpty(stored.ProtectedKey))
                {
                    byte[] sealedBytes = Convert.FromBase64String(stored.ProtectedKey);
                    byte[] plain = ProtectedData.Unprotect(sealedBytes, null, DataProtectionScope.CurrentUser);
                    options.Key = Encoding.UTF8.GetString(plain);
                }
            }
            catch (Exception)
            {
                // Unreadable file: start blank rather than crash the saver.
            }
            return options;
        }

        public void Save()
        {
            Directory.CreateDirectory(FolderPath);
            string address = (Address ?? "").Trim();
            string key = (Key ?? "").Trim();
            var stored = new StoredOptions { Address = address };
            if (key.Length > 0)
            {
                byte[] sealedBytes = ProtectedData.Protect(Encoding.UTF8.GetBytes(key), null, DataProtectionScope.CurrentUser);
                stored.ProtectedKey = Convert.ToBase64String(sealedBytes);
            }
            string json = JsonSerializer.Serialize(stored, new JsonSerializerOptions { WriteIndented = true });
            File.WriteAllText(FilePath, json);
        }
    }

    /// <summary>The home server, parsed from the options.</summary>
    internal sealed class ServerConfig
    {
        public const int DefaultPort = 58737;

        public Uri BaseUri { get; }
        public string Host { get; }
        public string Token { get; }
        public string Pin { get; }

        private ServerConfig(Uri baseUri, string host, string token, string pin)
        {
            BaseUri = baseUri;
            Host = host;
            Token = token;
            Pin = pin;
        }

        /// <summary>Returns null when no server is set up. Throws FeedException with a short reason when the options are wrong.</summary>
        public static ServerConfig? Parse(string rawAddress, string rawKey)
        {
            string address = (rawAddress ?? "").Trim();
            string key = (rawKey ?? "").Trim();
            // The pairing link the Windows app copies (parkwait://pair?...) can go in the Key field on its own.
            if (key.StartsWith("parkwait://", StringComparison.OrdinalIgnoreCase))
            {
                var q = new System.Collections.Generic.Dictionary<string, string>();
                int at = key.IndexOf('?');
                if (at >= 0)
                {
                    foreach (string pair in key.Substring(at + 1).Split('&'))
                    {
                        int eq = pair.IndexOf('=');
                        if (eq > 0) q[Uri.UnescapeDataString(pair.Substring(0, eq))] = Uri.UnescapeDataString(pair.Substring(eq + 1).Replace('+', ' '));
                    }
                }
                string linkPort = q.TryGetValue("port", out string? p) ? p : "58737";
                string linkHost = q.TryGetValue("host", out string? h) ? h : (q.TryGetValue("lan", out string? l) ? l : "");
                if (address.Length == 0 && linkHost.Length > 0) address = linkHost.Contains(':') ? $"[{linkHost}]:{linkPort}" : $"{linkHost}:{linkPort}";
                key = q.TryGetValue("key", out string? k) ? k : "";
            }
            if (address.Length == 0 && key.Length == 0) return null;
            if (address.Length == 0) throw new FeedException("Add the server address in Options");
            if (key.Length == 0) throw new FeedException("Add the server key in Options");

            // Key: pw1.<token>.<sha256hex>
            string[] parts = key.Split('.');
            if (parts.Length < 3 || parts[0] != "pw1") throw new FeedException("The key in Options isn't a ParkWait key");
            string pin = parts[parts.Length - 1].ToLowerInvariant();
            string token = string.Join(".", parts, 1, parts.Length - 2);
            if (pin.Length != 64 || !IsHex(pin) || token.Length == 0)
                throw new FeedException("The key in Options isn't a ParkWait key");

            // Address: host, IP, host:port, [v6]:port. Always https.
            string a = address;
            if (a.StartsWith("https://", StringComparison.OrdinalIgnoreCase)) a = a.Substring(8);
            else if (a.StartsWith("http://", StringComparison.OrdinalIgnoreCase)) a = a.Substring(7);
            int slash = a.IndexOf('/');
            if (slash >= 0) a = a.Substring(0, slash);

            string hostPart = a;
            int port = DefaultPort;
            if (a.StartsWith("["))
            {
                int close = a.IndexOf(']');
                if (close < 0) throw new FeedException("The server address isn't valid");
                hostPart = a.Substring(0, close + 1);
                string rest = a.Substring(close + 1);
                if (rest.StartsWith(":"))
                {
                    if (!int.TryParse(rest.Substring(1), out port)) throw new FeedException("The server port isn't valid");
                }
            }
            else
            {
                int colons = 0;
                foreach (char c in a) if (c == ':') colons++;
                if (colons == 1)
                {
                    int i = a.IndexOf(':');
                    hostPart = a.Substring(0, i);
                    if (!int.TryParse(a.Substring(i + 1), out port)) throw new FeedException("The server port isn't valid");
                }
                else if (colons > 1)
                {
                    hostPart = "[" + a + "]";
                }
            }
            if (hostPart.Length == 0 || port < 1 || port > 65535) throw new FeedException("The server address isn't valid");
            if (!Uri.TryCreate("https://" + hostPart + ":" + port + "/", UriKind.Absolute, out Uri? uri))
                throw new FeedException("The server address isn't valid");
            return new ServerConfig(uri, hostPart, token, pin);
        }

        private static bool IsHex(string s)
        {
            foreach (char c in s)
            {
                bool ok = (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
                if (!ok) return false;
            }
            return true;
        }
    }
}
