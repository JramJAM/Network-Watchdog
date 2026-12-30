// SPDX-FileCopyrightText: 2026 JramJAM
// SPDX-License-Identifier: LicenseRef-MIT-Plus-Commons-Clause-1.0
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using Map = System.Collections.Generic.Dictionary<string, object>;
using Items = System.Collections.Generic.List<object>;

namespace WatchdogAppearance
{
    // Windows PowerShell 5.1 has no System.Text.Json. ConvertFrom-Json folds
    // property names, accepts duplicate keys and can change dates and numbers.
    // Keep JSON scalars lossless, including extension data, on both runtimes.
    internal sealed class ThemeJson
    {
        private readonly string input;
        private int offset;
        private static readonly Regex Literal = new Regex(
            @"\G(?:true|false|null|-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)",
            RegexOptions.CultureInvariant);
        internal static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
        private const string Escapes = "\"\\/bfnrt";
        private const string Escaped = "\"\\/\b\f\n\r\t";
        internal sealed class Token
        {
            internal readonly string Raw;
            internal Token(string raw) { Raw = raw; }
        }

        private ThemeJson(string text) { input = text; }

        internal static Map Parse(byte[] bytes)
        {
            var reader = new ThemeJson(Utf8.GetString(bytes));
            if (reader.input.StartsWith("\uFEFF", StringComparison.Ordinal)) reader.offset++;
            var root = reader.Value(0) as Map;
            reader.Space();
            if (root == null || reader.offset != reader.input.Length) throw Invalid();
            return root;
        }

        private static InvalidDataException Invalid() { return new InvalidDataException("Invalid theme JSON."); }
        private void Space()
        {
            while (offset < input.Length && " \n\r\t".IndexOf(input[offset]) >= 0) offset++;
        }
        private bool Take(char c)
        {
            Space();
            if (offset >= input.Length || input[offset] != c) return false;
            offset++;
            return true;
        }

        private object Value(int depth)
        {
            if (Take('{'))
            {
                if (depth >= 64) throw Invalid();
                var result = new Map();
                if (Take('}')) return result;
                do
                {
                    var key = ReadString();
                    if (!Take(':') || result.ContainsKey(key)) throw Invalid();
                    result.Add(key, Value(depth + 1));
                } while (Take(','));
                if (!Take('}')) throw Invalid();
                return result;
            }
            if (Take('['))
            {
                if (depth >= 64) throw Invalid();
                var list = new Items();
                if (Take(']')) return list;
                do { list.Add(Value(depth + 1)); } while (Take(','));
                if (!Take(']')) throw Invalid();
                return list;
            }
            if (offset < input.Length && input[offset] == '"') return ReadString();
            Match scalar = Literal.Match(input, offset);
            if (!scalar.Success) throw Invalid();
            offset += scalar.Length;
            return new Token(scalar.Value);
        }

        private string ReadString()
        {
            if (!Take('"')) throw Invalid();
            var result = new StringBuilder();
            while (offset < input.Length)
            {
                char ch = input[offset++];
                if (ch == '"')
                {
                    string text = result.ToString();
                    Utf8.GetByteCount(text); // Also rejects unpaired escaped surrogates.
                    return text;
                }
                if (ch < ' ') throw Invalid();
                if (ch == '\\')
                {
                    if (offset == input.Length) throw Invalid();
                    char code = input[offset++];
                    if (code == 'u')
                    {
                        ushort hex;
                        if (input.Length - offset < 4 || !ushort.TryParse(input.Substring(offset, 4),
                            NumberStyles.AllowHexSpecifier, CultureInfo.InvariantCulture, out hex)) throw Invalid();
                        offset += 4;
                        ch = (char)hex;
                    }
                    else
                    {
                        int pos = Escapes.IndexOf(code);
                        if (pos < 0) throw Invalid();
                        ch = Escaped[pos];
                    }
                }
                result.Append(ch);
            }
            throw Invalid();
        }

        private static void Write(StringBuilder output, object value)
        {
            if (value is string)
            {
                output.Append('"');
                foreach (char c in (string)value)
                {
                    if (c == '"' || c == '\\') output.Append('\\').Append(c);
                    else if (c < ' ') output.Append("\\u").Append(((int)c).ToString("x4"));
                    else output.Append(c);
                }
                output.Append('"');
            }
            else if (value is Map)
            {
                output.Append('{');
                bool first = true;
                foreach (var entry in (Map)value)
                {
                    if (!first) output.Append(',');
                    Write(output, entry.Key);
                    output.Append(": ");
                    Write(output, entry.Value);
                    first = false;
                }
                output.Append('}');
            }
            else if (value is Items)
            {
                output.Append('[');
                var list = (Items)value;
                for (int i = 0; i < list.Count; i++)
                {
                    if (i > 0) output.Append(',');
                    Write(output, list[i]);
                }
                output.Append(']');
            }
            else output.Append(((Token)value).Raw);
        }

        internal static byte[] Encode(Map document)
        {
            var output = new StringBuilder();
            Write(output, document);
            return Utf8.GetBytes(output.ToString());
        }
    }

    public sealed class ThemeCollection
    {
        private const int Limit = 16 * 1024 * 1024;
        private const string Source = "https://github.com/JramJAM";
        private static readonly StringComparer Ids = StringComparer.OrdinalIgnoreCase;
        private static readonly string[] States = { "hover", "pressed", "selected", "focus", "disabled" };
        public static readonly string[] Roles = {
            "appBackground", "navigationBackground", "surface", "alternateSurface", "elevatedSurface",
            "primaryText", "secondaryText", "navigationText", "disabledText", "decorativeBorder",
            "controlBorder", "selectedBorder", "focusIndicator", "navigationFocus", "primaryAction",
            "onPrimaryAction", "primaryHover", "onPrimaryHover", "primaryPressed", "onPrimaryPressed",
            "secondaryAction", "onSecondaryAction", "inputBackground", "inputText", "placeholder",
            "inputBorder", "selectedBackground", "selectedForeground", "linkText", "linkHover",
            "modalScrim", "graphicAccent", "successBackground", "successForeground", "warningBackground",
            "warningForeground", "errorBackground", "errorForeground", "informationBackground", "informationForeground"
        };

        private static InvalidDataException Invalid() { return new InvalidDataException("Invalid theme or collection."); }

        private static string Text(Map item, string key, bool allowEmpty = false)
        {
            object field;
            if (!item.TryGetValue(key, out field) || !(field is string) ||
                (!allowEmpty && string.IsNullOrWhiteSpace((string)field))) throw Invalid();
            return (string)field;
        }

        private static int Number(Map item, string key)
        {
            var token = item[key] as ThemeJson.Token;
            int number;
            if (token == null || !int.TryParse(token.Raw, NumberStyles.None, CultureInfo.InvariantCulture,
                out number) || number <= 0) throw Invalid();
            return number;
        }

        // Compare the original significant digits, even for 1.00000000000000001,
        // negative underflow and exponent notation. Keep the original token on save.
        private static string Opacity(Map item)
        {
            if (!item.ContainsKey("scrimOpacity")) return null;
            var number = item["scrimOpacity"] as ThemeJson.Token;
            if (number == null || "tfn".IndexOf(number.Raw[0]) >= 0) throw Invalid();
            string[] parts = number.Raw.Split('e', 'E');
            string digits = parts[0].TrimStart('-');
            int point = digits.IndexOf('.');
            if (point < 0) point = digits.Length;
            digits = digits.Replace(".", "");
            string significant = digits.TrimStart('0');
            if (significant.Length == 0) return "0";
            if (number.Raw[0] == '-') throw Invalid();
            int exponent = 0;
            if (parts.Length == 2 && !int.TryParse(parts[1], NumberStyles.AllowLeadingSign,
                CultureInfo.InvariantCulture, out exponent))
            {
                if (parts[1][0] == '-') return "0";
                throw Invalid();
            }
            long position = (long)point + exponent - (digits.Length - significant.Length);
            significant = significant.TrimEnd('0');
            if (position > 1 || (position == 1 && significant != "1")) throw Invalid();
            if (position == 0 && significant == "48") return "0.48";
            if (position < -323) return "0";
            return number.Raw;
        }

        private static void Schema(Map item)
        {
            if (item.ContainsKey("schemaVersion") && Number(item, "schemaVersion") != 2) throw Invalid();
            item.Remove("schemaVersion");
            item.Remove("collectionVersion");
        }

        private static void Normalize(Map item)
        {
            Schema(item);
            Text(item, "name");
            if (item.ContainsKey("pairedThemeId"))
            {
                var partner = Text(item, "pairedThemeId");
                if (partner.Trim() != partner) throw Invalid();
            }
            if (item.ContainsKey("description") && Text(item, "description", true) == "") item.Remove("description");
            if (item.ContainsKey("sourceOrder")) { Number(item, "sourceOrder"); item.Remove("sourceOrder"); }
            string mode = Text(item, "appearance");
            if (mode != "light" && mode != "dark") throw Invalid();
            var colors = item["swatches"] as Map;
            var roles = item["roles"] as Map;
            if (colors == null || roles == null) throw Invalid();
            for (int i = 1; i <= 5; i++)
                if (!Regex.IsMatch(Text(colors, "s" + i), @"\A#[0-9a-fA-F]{6}\z")) throw Invalid();
            foreach (string role in Roles)
                if (!Regex.IsMatch(Text(roles, role), @"\As[1-5]\z")) throw Invalid();
            if (item.ContainsKey("treatments"))
            {
                var legacy = item["treatments"] as Map;
                if (legacy == null) throw Invalid();
                foreach (string key in States)
                    if (legacy.ContainsKey(key)) { Text(legacy, key); legacy.Remove(key); }
                if (Opacity(legacy) != null && !item.ContainsKey("scrimOpacity"))
                    item["scrimOpacity"] = legacy["scrimOpacity"];
                legacy.Remove("scrimOpacity");
                if (legacy.Count == 0) item.Remove("treatments");
            }
            if (Opacity(item) == "0.48") item.Remove("scrimOpacity");
        }

        private static Map Decode(byte[] bytes, bool single)
        {
            var root = ThemeJson.Parse(bytes);
            if (single && !root.ContainsKey("themes") && root.ContainsKey("swatches"))
                root = new Map { { "themes", new Items { root } } };
            if (root.ContainsKey("collectionVersion")) Text(root, "collectionVersion");
            Schema(root);
            root.Remove("Source");
            var list = root["themes"] as Items;
            if (list == null) throw Invalid();
            var ids = new HashSet<string>(Ids);
            foreach (object entry in list)
            {
                var item = entry as Map;
                if (item == null) throw Invalid();
                string id = Text(item, "id");
                if (id.Trim() != id || !ids.Add(id)) throw Invalid();
                Normalize(item);
            }
            return root;
        }

        private static void RejectLink(string file)
        {
            if ((File.GetAttributes(file) & FileAttributes.ReparsePoint) != 0)
                throw new IOException("Choose a regular file.");
        }

        private static byte[] Read(Stream file)
        {
            if (file.Length > Limit) throw Invalid();
            byte[] data = new byte[file.Length];
            for (int i = 0; i < data.Length;)
            {
                int count = file.Read(data, i, data.Length - i);
                if (count == 0) throw new EndOfStreamException();
                i += count;
            }
            return data;
        }

        private static byte[] Read(string file)
        {
            RejectLink(file);
            using (var stream = File.OpenRead(file)) return Read(stream);
        }

        private static byte[] Save(string target, Map data, byte[] expected)
        {
            var output = new Map { { "Source", Source } };
            foreach (var pair in data) output.Add(pair.Key, pair.Value);
            byte[] bytes = ThemeJson.Encode(output);
            if (bytes.Length > Limit) throw Invalid();
            Decode(bytes, false); // A standalone import may have gained two levels of nesting.
            string directory = Path.GetDirectoryName(Path.GetFullPath(target));
            RejectLink(directory);
            string temp = Path.Combine(directory, Path.GetRandomFileName());
            bool created = false;
            try
            {
                using (var file = File.Open(temp, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                {
                    created = true;
                    file.Write(bytes, 0, bytes.Length);
                    file.Flush(true);
                }
                if (expected == null) File.Move(temp, target);
                else
                {
                    RejectLink(target);
                    if ((File.GetAttributes(target) & FileAttributes.ReadOnly) != 0)
                        throw new IOException("Read-only collection.");
                    using (var existing = File.Open(target, FileMode.Open, FileAccess.ReadWrite, FileShare.Delete))
                    {
                        if (!expected.SequenceEqual(Read(existing))) throw new IOException("Collection changed on disk.");
#if WATCHDOG_UNIX
                        // Linux starts with umask 077. Keep the owner's existing
                        // permission bits when replacing an editable shared asset.
                        var mode = File.GetUnixFileMode(target);
                        if ((mode & (UnixFileMode.UserWrite | UnixFileMode.GroupWrite | UnixFileMode.OtherWrite)) == 0)
                            throw new IOException("Read-only collection.");
                        File.SetUnixFileMode(temp, mode & (UnixFileMode)511);
#endif
                        File.Replace(temp, target, null);
                    }
                }
                created = false;
                return bytes;
            }
            finally { if (created) File.Delete(temp); }
        }

        // Each snapshot owns its original bytes and its extension data. A missing
        // file contributes no entries. A failed read never becomes writable.
        private sealed class Catalog
        {
            internal readonly string FileName;
            internal readonly string Error;
            internal Map Document = new Map { { "themes", new Items() } };
            internal Items Entries { get { return (Items)Document["themes"]; } }
            private byte[] original;

            internal Catalog(string file)
            {
                FileName = Path.GetFullPath(file);
                try
                {
                    original = Read(FileName);
                    Document = Decode(original, false);
                }
                catch (FileNotFoundException) { }
                catch (DirectoryNotFoundException) { }
                catch (Exception ex)
                {
                    if (!(ex is IOException || ex is InvalidDataException || ex is UnauthorizedAccessException ||
                        ex is ArgumentException || ex is KeyNotFoundException)) throw;
                    Error = "Cannot read " + Path.GetFileName(file) + ". Repair it and reopen Color themes.";
                }
            }

            internal void CheckOwnership()
            {
                // A personal override added in another window can change which
                // file a removal targets even when the installed file is unchanged.
                if (Error != null && original == null)
                {
                    if (new Catalog(FileName).Error != null) return;
                    throw new IOException("Personal collection changed. Reopen Color themes.");
                }
                byte[] now = null;
                try { now = Read(FileName); }
                catch (FileNotFoundException) { }
                catch (DirectoryNotFoundException) { }
                if (original == null ? now != null : now == null || !original.SequenceEqual(now))
                    throw new IOException("Theme ownership changed. Reopen Color themes.");
            }

            internal void Commit(Items next)
            {
                if (Error != null) throw new IOException(Error);
                var copy = new Map(Document);
                copy["themes"] = next;
                if (original == null) Directory.CreateDirectory(Path.GetDirectoryName(FileName));
                original = Save(FileName, copy, original);
                Document = copy;
            }
        }

        private readonly Catalog defaults, personal;
        private readonly Dictionary<string, Map> records = new Dictionary<string, Map>(Ids);
        private readonly Dictionary<string, Catalog> owners = new Dictionary<string, Catalog>(Ids);
        private readonly bool readOnly;
        public string Warning { get; private set; }

        public ThemeCollection(string local, string bundled, bool checkOnly)
        {
            readOnly = checkOnly;
            defaults = new Catalog(bundled);
            personal = new Catalog(local);
            Warning = (defaults.Error + " " + personal.Error).Trim();
            Merge();
        }

        private void Merge()
        {
            records.Clear();
            owners.Clear();
            foreach (var source in new[] { defaults, personal })
                foreach (Map item in source.Entries)
                {
                    var id = (string)item["id"];
                    records[id] = item;
                    owners[id] = source;
                }
        }

        private Map Find(string id)
        {
            Map item;
            return records.TryGetValue(id, out item) ? item : null;
        }

        private static bool Paired(Map first, Map second)
        {
            return second != null && second.ContainsKey("pairedThemeId") &&
                Ids.Equals((string)second["pairedThemeId"], (string)first["id"]) &&
                (string)first["appearance"] != (string)second["appearance"];
        }

        // Send only validated display fields to GTK/Windows. Never serialize the
        // projection back over the full document or treat extensions as UI roles.
        public IEnumerable<Map> Views()
        {
            foreach (var t in records.Values.OrderBy(item => (string)item["name"], Ids))
            {
                Map other;
                string partner = null;
                if (t.ContainsKey("pairedThemeId") && records.TryGetValue((string)t["pairedThemeId"], out other)
                    && Paired(t, other)) partner = "theme:" + other["id"];
                var colors = new Map();
                for (int i = 1; i <= 5; i++) colors["s" + i] = ((Map)t["swatches"])["s" + i];
                var view = new Map {
                    { "id", t["id"] }, { "name", t["name"] }, { "appearance", t["appearance"] },
                    { "description", t.ContainsKey("description") ? t["description"] : "" },
                    { "swatches", colors }, { "roles", Roles.ToDictionary(k => k, k => ((Map)t["roles"])[k]) },
                    { "scrimOpacity", double.Parse(Opacity(t) ?? "0.48", CultureInfo.InvariantCulture) },
                    { "partnerKey", partner }, { "personal", owners[(string)t["id"]] == personal }
                };
                if (t.ContainsKey("pairedThemeId")) view["pairedThemeId"] = t["pairedThemeId"];
                yield return view;
            }
        }

        // Serialize the compare-and-replace interval across Settings processes.
        // The mutex leaves no lock file in either installation or profile.
        private void Commit(Catalog target, Items next)
        {
            if (readOnly) throw new IOException("Read-only session.");
            using (var gate = new System.Threading.Mutex(false, "JAM.NetworkWatchdog.ThemeWrite"))
            {
                try
                {
                    if (!gate.WaitOne(3000)) throw new IOException("Theme library busy.");
                }
                catch (System.Threading.AbandonedMutexException) { } // Acquired after an interrupted writer.
                try
                {
                    if (target == defaults) personal.CheckOwnership();
                    target.Commit(next);
                    Merge();
                }
                finally { gate.ReleaseMutex(); }
            }
        }

        // Compare normalized JSON independently of object property order.
        private static bool Equivalent(object left, object right)
        {
            if (left is Map && right is Map)
            {
                var a = (Map)left;
                var b = (Map)right;
                return a.Count == b.Count && a.All(p => b.ContainsKey(p.Key) && Equivalent(p.Value, b[p.Key]));
            }
            if (left is Items && right is Items)
            {
                var a = (Items)left;
                var b = (Items)right;
                return a.Count == b.Count && a.Select((value, i) => Equivalent(value, b[i])).All(equal => equal);
            }
            if (left is ThemeJson.Token && right is ThemeJson.Token)
                return ((ThemeJson.Token)left).Raw == ((ThemeJson.Token)right).Raw;
            return object.Equals(left, right);
        }

        public string Import(string[] paths)
        {
            if (personal.Error != null) throw new IOException(personal.Error);
            var next = new Items(personal.Entries);
            var known = new HashSet<string>(next.Cast<Map>().Select(t => (string)t["id"]), Ids);
            int skipped = 0;
            foreach (string file in paths)
            {
                var incoming = (Items)Decode(Read(file), true)["themes"];
                foreach (Map item in incoming)
                {
                    var id = (string)item["id"];
                    if (known.Contains(id) || Equivalent(item, Find(id))) { skipped++; continue; }
                    known.Add(id);
                    next.Add(item);
                }
            }
            int added = next.Count - personal.Entries.Count;
            if (added == 0) return skipped == 0 ? "This collection has no themes." :
                "Skipped " + skipped + ". All themes are already in your library.";
            Commit(personal, next);
            return (added == 1 ? "Added 1 theme." : "Added " + added + " themes.") +
                (skipped == 0 ? "" : " Skipped " + skipped + (skipped == 1 ? " existing ID." : " existing IDs."));
        }

        public void Remove(string id)
        {
            Catalog owner;
            if (!owners.TryGetValue(id, out owner)) throw Invalid();
            var next = new Items(owner.Entries);
            if (!next.Remove(Find(id))) throw Invalid();
            Commit(owner, next);
        }

        private void CheckDestination(string file)
        {
            var path = Path.GetFullPath(file);
            if (Ids.Equals(path, defaults.FileName) || Ids.Equals(path, personal.FileName))
                throw new IOException("Choose a file outside the two theme collections.");
        }

        private static string VariantFileName(Map theme, bool sameName)
        {
            string name = Text(theme, "name");
            if (sameName) name += Text(theme, "appearance") == "light" ? " Light" : " Dark";
            string stem = name.Split('.')[0].TrimEnd(' ').ToUpperInvariant();
            if (name.Length > 250 || (Path.DirectorySeparatorChar == '/' && ThemeJson.Utf8.GetByteCount(name) > 250)
                || name.Any(c => c < ' ' || "<>:\"/\\|?*".IndexOf(c) >= 0)
                || Regex.IsMatch(stem, @"\A(?:CON|PRN|AUX|NUL|CONIN\$|CONOUT\$|(?:COM|LPT)[1-9\u00b9\u00b2\u00b3])\z"))
                throw new InvalidDataException("Export each theme individually with a valid filename.");
            return name + ".json";
        }

        private void ExportSeparate(string folder, Items pair)
        {
            RejectLink(folder);
            bool sameName = Ids.Equals(Text((Map)pair[0], "name"), Text((Map)pair[1], "name"));
            var paths = pair.Cast<Map>().Select(t => Path.Combine(folder, VariantFileName(t, sameName))).ToArray();
            foreach (string path in paths) CheckDestination(path);
            if (Ids.Equals(paths[0], paths[1]) || paths.Any(p => File.Exists(p) || Directory.Exists(p)))
                throw new IOException("Choose a folder with two unused filenames.");
            // Stage both documents before publishing either. If a second writer
            // races us, never overwrite or remove anything at the final names.
            var staged = new List<string>();
            try
            {
                foreach (Map variant in pair)
                {
                    var target = Path.Combine(folder, Path.GetRandomFileName());
                    var copy = new Map(owners[(string)variant["id"]].Document);
                    copy["themes"] = new Items { variant };
                    Save(target, copy, null);
                    staged.Add(target);
                }
                for (int i = 0; i < 2; i++)
                {
                    File.Move(staged[i], paths[i]);
                    staged[i] = null;
                }
            }
            finally
            {
                foreach (var temp in staged) if (temp != null) File.Delete(temp);
            }
        }

        public void Export(string file, string id, string kind)
        {
            if (kind != "separate" && !string.Equals(Path.GetExtension(file), ".json", StringComparison.OrdinalIgnoreCase))
                throw Invalid();
            if (kind != "separate") CheckDestination(file);
            var copy = new Map(defaults.Document);
            foreach (var field in personal.Document) copy[field.Key] = field.Value;
            copy["themes"] = records.Values.Cast<object>().ToList();
            if (kind != "all")
            {
                var theme = Find(id);
                if (theme == null) throw Invalid();
                var subset = new Items { theme };
                if (kind == "linked" || kind == "separate")
                {
                    var partner = Find(Text(theme, "pairedThemeId"));
                    if (!Paired(theme, partner)) throw Invalid();
                    if ((string)theme["appearance"] == "light") subset.Add(partner);
                    else subset.Insert(0, partner);
                    if (kind == "separate")
                    {
                        ExportSeparate(file, subset);
                        return;
                    }
                }
                else if (kind != "single") throw Invalid();
                if (subset.Cast<Map>().All(t => owners[(string)t["id"]] == owners[id]))
                    copy = new Map(owners[id].Document);
                copy["themes"] = subset;
            }
            Save(file, copy, null);
        }
    }
}
