using System;
using System.Collections;
using System.Collections.Generic;
using System.Globalization;
using System.Management.Automation;
using static M365Workbench.InventoryValue;

namespace M365Workbench
{
    // Metadata only. Keep the Windows UI independent of Graph and the worker
    // runspace, and avoid a PowerShell pipeline per field of every device.
    public static class InventoryValue
    {
        internal const string Missing = "\u2014";

        public static string DeviceId(object value)
        {
            if (value is Guid id) return id == Guid.Empty ? null : id.ToString("D");
            return value is string text && Guid.TryParse(text, out id) && id != Guid.Empty
                ? id.ToString("D") : null;
        }

        internal static object Field(PSObject record, string key)
        {
            object value = record?.Properties[key]?.Value;
            // Extended scalar values retain a PSObject wrapper. Unwrap the
            // underlying type without stripping properties from JSON records.
            return value is PSObject wrapped && wrapped.BaseObject is not PSCustomObject
                ? wrapped.BaseObject : value;
        }

        internal static string Text(PSObject record, string key)
        {
            object value = Field(record, key);
            return value == null ? string.Empty : value as string ?? LanguagePrimitives.ConvertTo<string>(value);
        }
        internal static string IfBlank(string value, string alternative) =>
            string.IsNullOrWhiteSpace(value) ? alternative : value;

        internal static DateTimeOffset? Date(object value)
        {
            if (value == null || value is string text && string.IsNullOrWhiteSpace(text)) return null;
            if (value is DateTimeOffset offset) return offset;
            return LanguagePrimitives.TryConvertTo<DateTimeOffset>(value, CultureInfo.InvariantCulture, out offset)
                ? offset : (DateTimeOffset?)null;
        }

        internal static string DisplayDate(DateTimeOffset? value, string empty = Missing) =>
            value?.ToLocalTime().ToString("MMM d, yyyy h:mm tt") ?? empty;

        public static string ComplianceLabel(string state) => state?.Trim().ToLowerInvariant() switch
        {
            "compliant" => "Compliant",
            "noncompliant" => "Not compliant",
            "conflict" => "Conflict",
            "error" => "Error",
            "ingraceperiod" => "Grace period",
            _ => "Unknown"
        };
    }

    // Validate response shape before exposing any records. Keep the original
    // continuation string because its query parameters are opaque to the app.
    public sealed class InventoryPage
    {
        public object[] Items { get; }
        public string NextLink { get; }

        public InventoryPage(PSObject response, string collectionPath)
        {
            if (Field(response, "value") is not object[] records)
                throw new InvalidOperationException("Microsoft Graph returned a malformed collection.");
            foreach (object item in records)
            {
                if (item is not PSObject record || DeviceId(Field(record, "id")) == null)
                    throw new InvalidOperationException("Microsoft Graph returned a malformed collection record.");
            }
            Items = records;
            object link = Field(response, "@odata.nextLink");
            if (link == null) return;
            if (link is not string text || !Uri.TryCreate(text, UriKind.Absolute, out Uri uri) ||
                uri.Scheme != Uri.UriSchemeHttps || uri.Host != "graph.microsoft.com" || !uri.IsDefaultPort ||
                uri.UserInfo.Length != 0 || uri.Fragment.Length != 0 ||
                !string.Equals(uri.AbsolutePath, collectionPath, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("Microsoft Graph returned an invalid collection page link.");
            NextLink = text;
        }
    }

    // A single refresh owns the lookup. PowerShell controls the transport and
    // cancellation, and only validated collection pages reach the assignment map.
    public sealed class PrimaryUserLookup
    {
        private sealed class Request
        {
            public readonly string Path;
            public string Url;
            public HashSet<string> Pages;
            public readonly HashSet<Guid> Seen = new HashSet<Guid>();
            public readonly List<PSObject> Users = new List<PSObject>();

            public Request(string id)
            {
                Path = "/deviceManagement/managedDevices/" + id + "/users";
                Url = Path + "?$select=id,displayName,userPrincipalName";
            }
        }

        private readonly Queue<Request> pending = new Queue<Request>();
        private readonly Dictionary<string, Request> batch = new Dictionary<string, Request>();
        private readonly Dictionary<string, Request> devices = new Dictionary<string, Request>(StringComparer.OrdinalIgnoreCase);
        // Bound the entire inventory refresh, including paginated assignments.
        private int retries;
        private int remainingWait = 30;
        public int RetryAfterSeconds { get; private set; }
        public bool HasNext => pending.Count > 0 || RetryAfterSeconds > 0;

        public PrimaryUserLookup(object[] managed)
        {
            var canonical = new Dictionary<string, Request>(StringComparer.Ordinal);
            foreach (object item in managed ?? Array.Empty<object>())
            {
                if (item == null) continue;
                var device = PSObject.AsPSObject(item);
                if (!string.Equals(Text(device, "operatingSystem"), "Windows", StringComparison.OrdinalIgnoreCase)) continue;
                string id = DeviceId(Field(device, "id"));
                if (id == null) throw new InvalidOperationException("Intune returned an invalid managed-device ID.");
                if (!canonical.TryGetValue(id, out var request))
                {
                    canonical[id] = request = new Request(id);
                    pending.Enqueue(request);
                }
                devices[Text(device, "id")] = request;
            }
        }

        public string NextBody()
        {
            if (!HasNext || (batch.Count != 0 && RetryAfterSeconds == 0))
                throw new InvalidOperationException("No batch is ready.");
            var requests = new List<object>(20);
            if (RetryAfterSeconds > 0)
            {
                // Preserve the original correlation IDs and exact page URLs.
                // Never mix new work into a retry.
                RetryAfterSeconds = 0;
                foreach (var pair in batch)
                    requests.Add(new { id = pair.Key, method = "GET", url = pair.Value.Url });
            }
            else
            {
                while (pending.Count > 0 && requests.Count < 20)
                {
                    string id = (requests.Count + 1).ToString(CultureInfo.InvariantCulture);
                    var request = pending.Dequeue();
                    batch.Add(id, request);
                    requests.Add(new { id, method = "GET", url = request.Url });
                }
            }
            return System.Text.Json.JsonSerializer.Serialize(new { requests });
        }

        private int DelayFor(PSObject record)
        {
            // Missing headers use exponential backoff. An unrecognized or
            // excessive server delay ends this refresh instead of retrying early.
            object headers = Field(record, "headers");
            if (headers == null) return 1 << retries;
            if (headers is not PSObject fields) return -1;
            var header = fields.Properties["Retry-After"];
            if (header == null) return 1 << retries;
            object value = Field(fields, "Retry-After");
            if (value is not (string or int or long) ||
                !int.TryParse(Convert.ToString(value, CultureInfo.InvariantCulture), NumberStyles.None,
                    CultureInfo.InvariantCulture, out int seconds)) return -1;
            return Math.Max(1, seconds);
        }

        public List<int> Accept(PSObject envelope)
        {
            if (Field(envelope, "responses") is not object[] responses)
                throw new InvalidOperationException("Invalid Intune primary-user batch response.");
            bool invalid = responses.Length != batch.Count;
            var seen = new HashSet<string>();
            var failures = new List<int>();
            foreach (object item in responses)
            {
                if (item is not PSObject record || Field(record, "status") is not (int or long))
                {
                    invalid = true;
                    continue;
                }
                long status = Convert.ToInt64(Field(record, "status"), CultureInfo.InvariantCulture);
                // A missing or unknown correlation ID invalidates every result,
                // but a reported 401 or service outage must still reach the UI.
                if (status >= 100 && status <= 599 && status != 200) failures.Add((int)status);
                if (Field(record, "id") is not string id || !batch.ContainsKey(id) ||
                    !seen.Add(id) || status < 100 || status > 599) invalid = true;
            }
            // Inspect all statuses before any bodies, including out-of-order
            // failures where one response indicates a lost connection.
            if (failures.Count != 0 && (invalid || retries >= 2 || failures.Exists(status => status != 429)))
                return failures;
            if (invalid) throw new InvalidOperationException("Incomplete or invalid Intune primary-user batch response.");

            int wait = 0;
            foreach (PSObject record in responses)
            {
                string id = (string)Field(record, "id");
                var request = batch[id];
                if (failures.Count != 0)
                {
                    if (Convert.ToInt64(Field(record, "status"), CultureInfo.InvariantCulture) == 429)
                    {
                        int delay = DelayFor(record);
                        if (delay < 0 || delay > remainingWait) return failures;
                        wait = Math.Max(wait, delay);
                        continue;
                    }
                    batch.Remove(id);
                }
                var page = new InventoryPage(Field(record, "body") as PSObject, "/v1.0" + request.Path);
                foreach (PSObject user in page.Items)
                {
                    if (Field(user, "displayName") is not (null or string) || Field(user, "userPrincipalName") is not (null or string))
                        throw new InvalidOperationException("Invalid Intune primary-user details.");
                    if (request.Seen.Add(Guid.Parse(Text(user, "id")))) request.Users.Add(user);
                }
                if (page.NextLink == null) continue;
                request.Pages ??= new HashSet<string>(StringComparer.Ordinal) { request.Url };
                int start = page.NextLink.IndexOf('?');
                request.Url = start < 0 ? request.Path : request.Path + page.NextLink.Substring(start);
                if (request.Pages.Count >= 100 || !request.Pages.Add(request.Url))
                    throw new InvalidOperationException("Intune primary-user pagination did not complete safely.");
                pending.Enqueue(request);
            }
            if (wait > 0)
            {
                retries++;
                remainingWait -= wait;
                RetryAfterSeconds = wait;
                failures.Clear();
            }
            else batch.Clear();
            return failures;
        }

        public Hashtable Results()
        {
            if (HasNext || batch.Count != 0) throw new InvalidOperationException("Primary-user lookup is incomplete.");
            var result = new Hashtable(devices.Count, StringComparer.OrdinalIgnoreCase);
            foreach (var pair in devices) result[pair.Key] = pair.Value.Users.ToArray();
            return result;
        }
    }

    public sealed class RecoveryKeyInfo
    {
        public string Id { get; }
        public string DeviceId { get; }
        public DateTimeOffset? CreatedDateTime { get; }
        public string CreatedDisplay { get; }
        public string VolumeType { get; }
        public string VolumeDisplay { get; }
        public string SelectorDisplay { get; }

        public RecoveryKeyInfo(string id, string deviceId, PSObject metadata)
        {
            Id = id;
            DeviceId = deviceId;
            CreatedDateTime = Date(Field(metadata, "createdDateTime"));
            CreatedDisplay = DisplayDate(CreatedDateTime);
            VolumeType = Text(metadata, "volumeType");
            VolumeDisplay = VolumeType.ToLowerInvariant() switch
            {
                "1" or "operatingsystemvolume" => "Operating system volume",
                "2" or "fixeddatavolume" => "Fixed data volume",
                "3" or "removabledatavolume" => "Removable data volume",
                _ => "Unknown volume"
            };
            SelectorDisplay = $"{VolumeDisplay}  \u2022  {CreatedDisplay}  \u2022  ID {Id}";
        }

        internal static int NewestFirst(RecoveryKeyInfo a, RecoveryKeyInfo b)
        {
            int order = (b.CreatedDateTime ?? DateTimeOffset.MinValue).CompareTo(a.CreatedDateTime ?? DateTimeOffset.MinValue);
            return order != 0 ? order : string.CompareOrdinal(a.Id, b.Id);
        }
    }

    // One group per canonical device ID. Identity conflicts invalidate the
    // snapshot before any of its rows can replace the operator's current view.
    public static class InventoryIndex
    {
        // A device can be re-enrolled. A single enrollment cannot refer to
        // two directory IDs. Keep a pending registration only if no linked
        // version was returned, regardless of the order of overlapping pages.
        public static Hashtable CurrentManaged(object[] devices)
        {
            var current = new Hashtable(StringComparer.OrdinalIgnoreCase);
            var owners = new Dictionary<string, string>(StringComparer.Ordinal);
            foreach (object item in devices ?? Array.Empty<object>())
            {
                if (item == null) continue;
                var device = PSObject.AsPSObject(item);
                if (!string.Equals(Text(device, "operatingSystem"), "Windows", StringComparison.OrdinalIgnoreCase)) continue;
                string directoryId = DeviceId(Field(device, "azureADDeviceId"));
                string managedId = DeviceId(Field(device, "id"));
                if (managedId != null)
                {
                    if (owners.TryGetValue(managedId, out var owner))
                    {
                        if (directoryId == null) continue;
                        if (owner != directoryId)
                            throw new InvalidOperationException("An Intune managed-device ID has conflicting Entra device associations.");
                    }
                    else if (directoryId != null)
                    {
                        owners.Add(managedId, directoryId);
                        current.Remove("intune:" + managedId);
                    }
                }
                string key = directoryId != null ? "entra:" + directoryId : "intune:" + (managedId ?? Text(device, "id"));
                if (current[key] is PSObject previous && !IsNewer(device, previous)) continue;
                current[key] = device;
            }
            return current;
        }

        private static bool IsNewer(PSObject candidate, PSObject previous)
        {
            foreach (string field in new[] { "lastSyncDateTime", "enrolledDateTime" })
            {
                var a = Date(Field(candidate, field)) ?? DateTimeOffset.MinValue;
                var b = Date(Field(previous, field)) ?? DateTimeOffset.MinValue;
                if (a != b) return a > b;
            }
            string aId = DeviceId(Field(candidate, "id")) ?? Text(candidate, "id");
            string bId = DeviceId(Field(previous, "id")) ?? Text(previous, "id");
            return string.Compare(aId, bId, StringComparison.OrdinalIgnoreCase) < 0;
        }

        private sealed class Metadata
        {
            public PSObject Directory;
            public PSObject Laps;
            public List<RecoveryKeyInfo> Keys;
            public bool Matched;
        }

        public static List<DeviceRow> Join(IDictionary managed, object[] backups,
            object[] directory, object[] keys, IDictionary primaryUsers)
        {
            var groups = new Dictionary<string, Metadata>(StringComparer.Ordinal);
            Metadata Group(string id)
            {
                if (!groups.TryGetValue(id, out var group)) groups.Add(id, group = new Metadata());
                return group;
            }

            foreach (object item in backups ?? Array.Empty<object>())
            {
                if (item == null) continue;
                var backup = PSObject.AsPSObject(item);
                string id = DeviceId(Field(backup, "id"));
                if (id == null) continue;
                var group = Group(id);
                // Overlapping pages may arrive in either order. An older or
                // incomplete backup must not replace the most recent metadata.
                if (group.Laps == null ||
                    (Date(Field(backup, "lastBackupDateTime")) ?? DateTimeOffset.MinValue) >
                    (Date(Field(group.Laps, "lastBackupDateTime")) ?? DateTimeOffset.MinValue))
                    group.Laps = backup;
            }

            var directoryOwners = new Dictionary<string, string>(StringComparer.Ordinal);
            foreach (object item in directory ?? Array.Empty<object>())
            {
                if (item == null) continue;
                var entry = PSObject.AsPSObject(item);
                string id = DeviceId(Field(entry, "deviceId"));
                if (id == null) continue;
                string directoryId = DeviceId(Field(entry, "id"));
                if (directoryId != null)
                {
                    if (directoryOwners.TryGetValue(directoryId, out string owner) && owner != id)
                        throw new InvalidOperationException("An Entra object has conflicting device associations.");
                    directoryOwners[directoryId] = id;
                }
                var group = Group(id);
                string previousId = DeviceId(Field(group.Directory, "id"));
                if (previousId != null && directoryId == null) continue;
                if (previousId != null && previousId != directoryId)
                    throw new InvalidOperationException("An Entra device has conflicting directory objects.");
                // A sparse overlap cannot erase the OS used to decide whether
                // a directory-only device belongs in the Windows inventory.
                if (previousId != null && string.IsNullOrWhiteSpace(Text(entry, "operatingSystem")) &&
                    !string.IsNullOrWhiteSpace(Text(group.Directory, "operatingSystem"))) continue;
                group.Directory = entry;
            }

            var keyOwners = new Dictionary<string, (string Owner, int Position)>(StringComparer.Ordinal);
            foreach (object item in keys ?? Array.Empty<object>())
            {
                if (item == null) continue;
                var record = PSObject.AsPSObject(item);
                string id = DeviceId(Field(record, "deviceId"));
                string keyId = DeviceId(Field(record, "id"));
                if (id == null || keyId == null) continue;
                var records = Group(id).Keys ??= new List<RecoveryKeyInfo>();
                var key = new RecoveryKeyInfo(keyId, id, record);
                if (keyOwners.TryGetValue(keyId, out var previous))
                {
                    if (previous.Owner != id) throw new InvalidOperationException("BitLocker metadata has conflicting device associations.");
                    var old = records[previous.Position];
                    if (RecoveryKeyInfo.NewestFirst(key, old) < 0 ||
                        (key.CreatedDateTime == old.CreatedDateTime && old.VolumeDisplay == "Unknown volume" && key.VolumeDisplay != old.VolumeDisplay))
                        records[previous.Position] = key;
                    continue;
                }
                keyOwners.Add(keyId, (id, records.Count));
                records.Add(key);
            }

            var rows = new List<DeviceRow>(Math.Max(managed.Count, groups.Count));
            foreach (object item in managed.Values)
            {
                var device = PSObject.AsPSObject(item);
                string id = DeviceId(Field(device, "azureADDeviceId"));
                Metadata group = null;
                if (id != null && groups.TryGetValue(id, out group)) group.Matched = true;
                rows.Add(new DeviceRow(id, device, group?.Laps, group?.Keys, group?.Directory, primaryUsers));
            }
            foreach (var pair in groups)
            {
                var group = pair.Value;
                if (group.Matched) continue;
                if (group.Laps == null && group.Keys == null &&
                    !string.Equals(Text(group.Directory, "operatingSystem"), "Windows", StringComparison.OrdinalIgnoreCase)) continue;
                rows.Add(new DeviceRow(pair.Key, null, group.Laps, group.Keys, group.Directory, null));
            }
            var comparer = StringComparer.CurrentCultureIgnoreCase;
            rows.Sort((a, b) =>
            {
                int name = comparer.Compare(a.DeviceName, b.DeviceName);
                return name != 0 ? name : comparer.Compare(a.UserPrincipalName, b.UserPrincipalName);
            });
            return rows;
        }
    }

    // Count the snapshot and find the same device in a single pass.
    public sealed class InventorySummary
    {
        public int Laps { get; }
        public int BitLocker { get; }
        public int EntraOnly { get; }
        public DeviceRow PreviousRow { get; }

        public InventorySummary(DeviceRow[] devices, DeviceRow previous)
        {
            string linked = previous?.EntraDeviceId;
            string pending = string.IsNullOrEmpty(linked) ? DeviceId(previous?.IntuneDeviceId) : null;
            foreach (var row in devices)
            {
                if (row.LapsAvailable) Laps++;
                if (row.BitLockerAvailable) BitLocker++;
                if (row.IsEntraOnly) EntraOnly++;
                if (PreviousRow != null) continue;
                if ((!string.IsNullOrEmpty(linked) && row.EntraDeviceId == linked) ||
                    (pending != null && string.IsNullOrEmpty(row.EntraDeviceId) && DeviceId(row.IntuneDeviceId) == pending)) PreviousRow = row;
            }
        }
    }

    public sealed class DeviceRow
    {
        public string IntuneDeviceId { get; }
        public string EntraDeviceId { get; }
        public string IdentityDisplay => EntraDeviceId.Length > 0 ? "Entra device ID " + EntraDeviceId :
            DeviceId(IntuneDeviceId) is string id ? "Intune device ID " + id : "Device ID unavailable";
        public string EntraObjectId { get; }
        public string DeviceName { get; }
        public string DeviceToolTip => DeviceName + Environment.NewLine + IdentityDisplay;
        public string PrimaryUser { get; }
        public string UserPrincipalName { get; }
        public string SerialNumber { get; }
        public string Manufacturer { get; }
        public string Model { get; }
        public string OperatingSystem { get; }
        public string OSVersion { get; }
        public DateTimeOffset? LastSyncDateTime { get; }
        public string LastSyncDisplay { get; }
        public string ComplianceState { get; }
        public string ComplianceDisplay { get; }
        public bool LapsAvailable { get; }
        public string LapsStatus { get; }
        public DateTimeOffset? LastBackupDateTime { get; }
        public string LastBackupDisplay { get; }
        public DateTimeOffset? RefreshDateTime { get; }
        public string RefreshDateDisplay { get; }
        public RecoveryKeyInfo[] BitLockerKeys { get; }
        public bool BitLockerAvailable { get; }
        public int BitLockerKeyCount { get; }
        public string BitLockerStatus { get; }
        public DateTimeOffset? BitLockerNewestDateTime { get; }
        public string BitLockerNewestDisplay { get; }
        public bool RecoveryAvailable { get; }
        public string TrustType { get; }
        public string TrustTypeDisplay { get; }
        public object EntraAccountEnabled { get; }
        public DateTimeOffset? EntraLastSignInDateTime { get; }
        public string EntraLastSignInDisplay { get; }
        public string DeviceOwnerType { get; }
        public string DeviceOwnerDisplay { get; }
        public string DeviceEnrollmentType { get; }
        public string ManagementAgent { get; }
        public bool? IsEncrypted { get; }
        public string IsEncryptedDisplay { get; }
        public DateTimeOffset? EnrolledDateTime { get; }
        public string EnrolledDateDisplay { get; }
        public string InventorySource { get; }
        public bool IsIntuneManaged { get; }
        public bool IsEntraOnly { get; }
        public bool IsRecoveryMetadataOnly { get; }
        public string ManagementStateDisplay { get; }
        public string ManagementStateDescription { get; }
        public bool IsStale { get; }
        public string SearchText { get; }

        private readonly int metadataLength;

        public static bool IsKeyQuery(string query) =>
            query.Length >= 8 && System.Text.RegularExpressions.Regex.IsMatch(query, "^[a-fA-F0-9]{8}[a-fA-F0-9-]*$");

        // WPF evaluates this predicate on the UI thread for every row.
        public static Predicate<object> Filter(string query, bool readyOnly, bool entraOnly)
        {
            query = query.Trim().ToLowerInvariant();
            if (!readyOnly && !entraOnly && query.Length == 0) return null;
            bool keyQuery = IsKeyQuery(query);
            return item => item is DeviceRow row &&
                (!readyOnly || row.RecoveryAvailable) && (!entraOnly || row.IsEntraOnly) &&
                (query.Length == 0 || row.Matches(query, keyQuery));
        }

        private bool Matches(string query, bool keyQuery)
        {
            if (!keyQuery) return SearchText.Contains(query, StringComparison.Ordinal);
            // An ID prefix must match the start of a key. Keep ordinary
            // substring matching for all the other device and user fields.
            if (SearchText.IndexOf(query, 0, metadataLength, StringComparison.Ordinal) >= 0) return true;
            foreach (var key in BitLockerKeys)
                if (key.Id.StartsWith(query, StringComparison.Ordinal)) return true;
            return false;
        }

        public DeviceRow(string deviceId, PSObject managed, PSObject laps, List<RecoveryKeyInfo> keys,
                         PSObject entra, IDictionary primaryUsers)
        {
            IntuneDeviceId = Text(managed, "id");
            EntraDeviceId = deviceId ?? string.Empty;
            EntraObjectId = Text(entra, "id");
            IsIntuneManaged = managed != null;
            IsEntraOnly = managed == null && entra != null;
            IsRecoveryMetadataOnly = managed == null && entra == null;
            DeviceName = Text(managed, "deviceName");
            if (string.IsNullOrWhiteSpace(DeviceName)) DeviceName = Text(laps, "deviceName");
            if (string.IsNullOrWhiteSpace(DeviceName)) DeviceName = Text(entra, "displayName");
            if (string.IsNullOrWhiteSpace(DeviceName))
                DeviceName = EntraDeviceId.Length > 0 ? "Device ID " + EntraDeviceId : "Unnamed device";

            // Only the Intune assignment read is authoritative. Enrollment
            // identity must never be used to fill an empty or unknown result.
            PrimaryUser = IsEntraOnly ? "Unassigned" : "Unavailable";
            UserPrincipalName = string.Empty;
            if (IsIntuneManaged && primaryUsers?[IntuneDeviceId] is object assigned)
            {
                var assignments = assigned as IEnumerable ?? new[] { assigned };
                var names = new List<string>();
                var upns = new List<string>();
                foreach (object assignment in assignments)
                {
                    var user = PSObject.AsPSObject(assignment);
                    string upn = Text(user, "userPrincipalName");
                    if (!string.IsNullOrWhiteSpace(upn)) upns.Add(upn);
                    string name = IfBlank(Text(user, "displayName"), upn);
                    names.Add(IfBlank(name, "Assigned user (details unavailable)"));
                }
                PrimaryUser = names.Count == 0 ? "Unassigned" : string.Join("; ", names);
                UserPrincipalName = string.Join("; ", upns);
            }

            string serial = Text(managed, "serialNumber");
            string model = Text(managed, "model");
            if (string.IsNullOrWhiteSpace(model)) model = Text(entra, "model");
            SerialNumber = IfBlank(serial, Missing);
            Model = IfBlank(model, Missing);
            Manufacturer = Text(managed, "manufacturer");
            if (string.IsNullOrWhiteSpace(Manufacturer)) Manufacturer = Text(entra, "manufacturer");
            OperatingSystem = Text(managed, "operatingSystem");
            if (string.IsNullOrWhiteSpace(OperatingSystem)) OperatingSystem = Text(entra, "operatingSystem");
            if (string.IsNullOrWhiteSpace(OperatingSystem) && laps != null) OperatingSystem = "Windows";
            OSVersion = Text(managed, "osVersion");
            if (string.IsNullOrWhiteSpace(OSVersion)) OSVersion = Text(entra, "operatingSystemVersion");

            LastSyncDateTime = Date(Field(managed, "lastSyncDateTime"));
            IsStale = IsIntuneManaged && LastSyncDateTime < DateTimeOffset.Now.AddDays(-30);
            if (IsIntuneManaged)
            {
                InventorySource = "Microsoft Intune";
                ManagementStateDisplay = "Intune managed";
                ManagementStateDescription = "A matching Microsoft Intune managed-device record was found.";
                LastSyncDisplay = DisplayDate(LastSyncDateTime, "Never");
            }
            else if (IsEntraOnly)
            {
                InventorySource = "Microsoft Entra";
                ManagementStateDisplay = "Entra only";
                ManagementStateDescription = "This device exists in Microsoft Entra with no matching Intune managed-device record. It may be intentionally unmanaged, unenrolled, or stale.";
                LastSyncDisplay = "Not in Intune";
            }
            else
            {
                InventorySource = "Recovery metadata";
                ManagementStateDisplay = "Recovery only";
                ManagementStateDescription = "Recovery metadata was returned without a matching Microsoft Entra or Intune device record.";
                LastSyncDisplay = "No Intune record";
            }

            ComplianceState = Text(managed, "complianceState");
            ComplianceDisplay = ComplianceLabel(ComplianceState);
            LapsAvailable = laps != null && EntraDeviceId.Length > 0;
            LapsStatus = LapsAvailable ? "Ready" : "Not backed up";
            LastBackupDateTime = Date(Field(laps, "lastBackupDateTime"));
            LastBackupDisplay = DisplayDate(LastBackupDateTime);
            RefreshDateTime = Date(Field(laps, "refreshDateTime"));
            RefreshDateDisplay = DisplayDate(RefreshDateTime);

            BitLockerKeys = keys?.ToArray() ?? Array.Empty<RecoveryKeyInfo>();
            BitLockerKeyCount = BitLockerKeys.Length;
            if (BitLockerKeyCount > 1) Array.Sort(BitLockerKeys, RecoveryKeyInfo.NewestFirst);
            BitLockerAvailable = BitLockerKeyCount > 0;
            BitLockerStatus = BitLockerKeyCount switch { 0 => "No key", 1 => "1 key", _ => $"{BitLockerKeyCount} keys" };
            BitLockerNewestDateTime = BitLockerAvailable ? BitLockerKeys[0].CreatedDateTime : null;
            BitLockerNewestDisplay = BitLockerAvailable ? BitLockerKeys[0].CreatedDisplay : Missing;
            RecoveryAvailable = LapsAvailable || BitLockerAvailable;

            TrustType = Text(entra, "trustType");
            TrustTypeDisplay = TrustType.ToLowerInvariant() switch
            {
                "azuread" => "Microsoft Entra joined",
                "serverad" => "Hybrid Microsoft Entra joined",
                "workplace" => "Microsoft Entra registered",
                _ => Missing
            };
            EntraAccountEnabled = Field(entra, "accountEnabled");
            EntraLastSignInDateTime = Date(Field(entra, "approximateLastSignInDateTime"));
            EntraLastSignInDisplay = DisplayDate(EntraLastSignInDateTime);
            DeviceOwnerType = Text(managed, "managedDeviceOwnerType");
            DeviceOwnerDisplay = DeviceOwnerType.ToLowerInvariant() switch
            {
                "company" => "Corporate",
                "personal" => "Personal",
                _ => Missing
            };
            DeviceEnrollmentType = IfBlank(Text(managed, "deviceEnrollmentType"), Missing);
            ManagementAgent = IfBlank(Text(managed, "managementAgent"), Missing);
            IsEncrypted = Field(managed, "isEncrypted") as bool?;
            IsEncryptedDisplay = IsEncrypted switch { true => "Yes", false => "No", _ => Missing };
            EnrolledDateTime = Date(Field(managed, "enrolledDateTime"));
            EnrolledDateDisplay = DisplayDate(EnrolledDateTime);

            var fields = new List<string>(12 + BitLockerKeyCount)
            {
                DeviceName, PrimaryUser, UserPrincipalName, serial, model, Manufacturer,
                OSVersion, EntraDeviceId, EntraObjectId, InventorySource, ManagementStateDisplay, LastSyncDisplay
            };
            foreach (var key in BitLockerKeys) fields.Add(key.Id);
            SearchText = string.Join(" ", fields).ToLowerInvariant();
            metadataLength = SearchText.Length;
            foreach (var key in BitLockerKeys) metadataLength -= 1 + key.Id.Length;
        }
    }
}
