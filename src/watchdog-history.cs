// SPDX-FileCopyrightText: 2026 JramJAM
// SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
using System;
using System.Collections.Generic;
using System.IO;
using System.Globalization;
using System.Linq;
using System.Text;

namespace WatchdogAppearance {
    public sealed class EventHistory {
        private readonly Queue<string> recent = new Queue<string>(250);
        public string[] Entries { get { return recent.ToArray(); } }
        public bool Pending { get; private set; }

        public EventHistory(string directory, DateTimeOffset now, int days, bool cleanup) {
            if (days < 1 || days > 9999) throw new ArgumentOutOfRangeException("days");
            if (!Directory.Exists(directory)) return;
            CheckPath(directory);
            string path = Path.Combine(directory, "watchdog-events.log");
            foreach (string file in new[] { path + ".1", path }) {
                try {
                    CheckPath(file);
                    Filter(file, now.AddDays(-days), now, cleanup);
                } catch (FileNotFoundException) { }
                  catch (IOException) { Pending = true; }
                  catch (UnauthorizedAccessException) { Pending = true; }
            }
        }

        private static void CheckPath(string path) {
            if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("Unexpected history link.");
        }

        private void Filter(string file, DateTimeOffset cutoff, DateTimeOffset now, bool cleanup) {
            byte[] data;
            using (var input = File.Open(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            using (var reader = new BinaryReader(input)) {
                // Both normal files rotate at 1 MiB. Never rewrite an oversized partial read.
                const int limit = 2 * 1024 * 1024;
                if (input.Length > limit) {
                    input.Seek(-limit, SeekOrigin.End);
                    if (cleanup) Pending = true;
                    cleanup = false;
                }
                data = reader.ReadBytes((int)(input.Length - input.Position));
            }
            byte[] original = data;
            int start = data.Length >= 3 && data[0] == 239 && data[1] == 187 && data[2] == 191 ? 3 : 0;
            int kept = start;
            // Preserve the original bytes of unrecognized lines, including line endings.
            for (int pos = start; pos < data.Length;) {
                int lf = Array.IndexOf(data, (byte)10, pos);
                int next = lf < 0 ? data.Length : lf + 1;
                int length = next - pos;
                DateTimeOffset stamp;
                if (length >= 28 && data[pos + 26] == 32 && data[pos + 27] == 32 &&
                    DateTimeOffset.TryParseExact(Encoding.ASCII.GetString(data, pos, 26),
                        "yyyy-MM-dd HH:mm:ss zzz", CultureInfo.InvariantCulture, DateTimeStyles.None, out stamp)) {
                    if (stamp < cutoff) { pos = next; continue; }
                    if (stamp <= now) {
                        if (recent.Count == 250) recent.Dequeue();
                        recent.Enqueue(Encoding.UTF8.GetString(data, pos, length).TrimEnd('\r','\n'));
                    }
                }
                if (cleanup && kept != pos) {
                    if (data == original) data = (byte[])original.Clone();
                    Buffer.BlockCopy(original, pos, data, kept, length);
                }
                kept += length;
                pos = next;
            }
            if (!cleanup || kept == data.Length) return;

            // Cooperating writers use the mutex. Also reject any change or
            // an open writer from a legacy copy before committing the replacement.
            string temp = file + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try {
                if (kept > start) {
                    using (var output = new FileStream(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None)) {
                        output.Write(data, 0, kept);
                        output.Flush(true);
                    }
                }
                using (var guard = File.Open(file, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete))
                using (var reader = new BinaryReader(guard)) {
                    if (guard.Length != original.Length || !original.SequenceEqual(reader.ReadBytes(original.Length))) { Pending = true; return; }
                    if (kept == start) File.Delete(file);
                    else File.Replace(temp, file, null);
                }
            } finally { if (File.Exists(temp)) File.Delete(temp); }
        }
    }
}
