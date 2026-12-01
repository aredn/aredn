/*
 * Part of AREDN® -- Used for creating Amateur Radio Emergency Data Networks
 * Copyright (C) 2026 Mathison Ott
 * See Contributors file for additional contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation version 3 of the License, or (at your option)
 * any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 *
 * Additional Terms:
 *
 * Additional use restrictions exist on the AREDN® trademark and logo.
 * See AREDNLicense.txt for more info.
 *
 * Attributions to the AREDN® Project must be retained in the source code.
 * If importing this code into a new or existing project attribution
 * to the AREDN® project must be added to the source code.
 *
 * You must not misrepresent the origin of the material contained within.
 *
 * Modified versions must be modified to attribute to the original source
 * and be marked in reasonable ways as differentiate it from the original
 * version
 */

import * as fs from "fs";

const STATUS = "/tmp/time-sync-status.json";
const GPS_STATUS = "/tmp/gps-time-sync-status.json";
const MARKER = "/tmp/timesync";

function escapeHtml(value)
{
    return replace(replace(replace(replace(replace(value, /&/g, "&amp;"), /</g, "&lt;"), />/g, "&gt;"), /"/g, "&quot;"), /'/g, "&#39;");
}

function stamp(epoch)
{
    if (type(epoch) !== "int" || epoch <= 0) return "Not recorded";
    const t = gmtime(epoch);
    return sprintf("%04d-%02d-%02d %02d:%02d:%02d UTC", t.year, t.mon, t.mday, t.hour, t.min, t.sec);
}

function validUptime(value, now)
{
    return type(value) === "int" && value >= 0 && value <= now;
}

function ageText(seconds)
{
    if (seconds < 60) return sprintf("%ds ago", seconds);
    if (seconds < 3600) return sprintf("%dm %ds ago", int(seconds / 60), seconds % 60);
    if (seconds < 86400) return sprintf("%dh %dm ago", int(seconds / 3600), int(seconds % 3600 / 60));
    return sprintf("%dd %dh ago", int(seconds / 86400), int(seconds % 86400 / 3600));
}

function gpsSource(gps)
{
    const source = gps?.source;
    const kind = source?.kind === "local" ? "Local" : source?.kind === "network" ? "Network" : "Unknown";
    return kind + (source?.endpoint ? " · " + source.endpoint : "");
}

function validEndpoint(endpoint)
{
    return type(endpoint) === "string" && length(endpoint) > 0 && length(endpoint) <= 255 && !match(endpoint, /[\r\n]/);
}

function readRecord(files, path)
{
    try {
        return json(files.readfile(path));
    }
    catch (e) {
        return null;
    }
}

function validRecord(record, kind, now)
{
    return type(record) === "object" && record.version === 2 && record.kind === kind &&
        validUptime(record.checked_uptime, now);
}

function hasSuccess(record, now)
{
    return validUptime(record?.sync_uptime, now) &&
        record.sync_uptime <= record.checked_uptime &&
        type(record.sync_epoch) === "int" && record.sync_epoch > 0;
}

function history(record, now)
{
    return hasSuccess(record, now) ? {
        time: stamp(record.sync_epoch), age: ageText(now - record.sync_uptime)
    } : null;
}

function classify(sync, gps, ntp, now, markerMtime, gpsUpdate)
{
    sync = trim(sync || "");
    const result = {
        state: "pending", label: "STATUS UNKNOWN", sourceDisplay: "Unknown",
        source: "Unknown", clockSource: "Unknown", clockUpdate: "Not recorded",
        lastSync: null, ntp: null, gpsAge: validUptime(gps?.checked_uptime, now) ?
            ageText(now - gps.checked_uptime) : "Not recorded",
        note: "No verified clock update recorded",
        detail: "No verified clock update has been recorded."
    };

    if (sync === "ntp") {
        result.clockSource = "NTP";
        result.sourceDisplay = "NTP";
        result.source = "NTP";
        result.label = "LAST SYNC · NTP";
        result.clockUpdate = "Native marker; details not recorded";
        result.note = "Last source: NTP; synchronization details not recorded";
        result.detail = "The native NTP marker does not establish current synchronization.";
        result.ntp = { endpoint: "Not recorded", mode: "Not recorded", stratum: "Not recorded", observation: "Not recorded", age: "Not recorded" };
        const valid = validRecord(ntp, "ntp", now) &&
            (ntp.mode === "oneshot" || ntp.mode === "daemon") &&
            type(markerMtime) === "int" && ntp.marker_mtime === markerMtime &&
            (ntp.mode === "daemon" ? ntp.endpoint === null : validEndpoint(ntp.endpoint));
        if (!valid) return result;

        const daemon = ntp.mode === "daemon";
        const age = now - ntp.checked_uptime;
        const fresh = age <= (daemon ? 900 : 86400);
        const synchronized = type(ntp.stratum) === "int" && ntp.stratum >= 1 && ntp.stratum < 16;
        result.source = ntp.endpoint || "Selected peer not exposed by NTP daemon";
        result.sourceDisplay = ntp.endpoint || "NTP";
        result.ntp = {
            endpoint: ntp.endpoint || "Not reported",
            mode: daemon ? "Continual" : "One-shot",
            stratum: daemon && type(ntp.stratum) === "int" ? "" + ntp.stratum : "Not reported",
            observation: stamp(ntp.observed_epoch),
            age: ageText(age)
        };

        if (daemon) {
            // A stratum/periodic callback reports daemon state, not a clock update time.
            result.state = !fresh || ntp.stratum === null ? "pending" : synchronized ? "locked" : "error";
            result.label = !fresh || ntp.stratum === null ? "LAST SYNC · NTP" :
                synchronized ? "SYNCED · NTP" : "UNSYNCED · NTP";
            result.clockUpdate = !fresh ? "Last report is stale" : ntp.stratum === null ? "Not reported" :
                synchronized ? "Daemon reports synchronized" : "Daemon reports unsynchronized";
            result.note = result.clockUpdate + "; last observation: " + result.ntp.age;
            result.detail = "The NTP daemon does not report its selected peer or exact last synchronization time.";
        }
        else {
            result.lastSync = history(ntp, now);
            result.state = fresh && result.lastSync ? "locked" : "pending";
            result.clockUpdate = result.lastSync ? "One-shot update succeeded" : "Not verified";
            if (!fresh) result.clockUpdate += "; old";
            result.note = result.clockUpdate + (result.lastSync ? "; " + result.lastSync.age : "");
            result.detail = "A successful one-shot update is not continuous clock synchronization.";
        }
        return result;
    }

    if (sync === "gps" || sync === "network gps" || (!sync && gps)) {
        const nativeGPS = sync === "gps" || sync === "network gps";
        const valid = validRecord(gpsUpdate, "gps", now) &&
            (gpsUpdate.source === "gps" || gpsUpdate.source === "network gps") &&
            validEndpoint(gpsUpdate.endpoint) &&
            (gpsUpdate.outcome === "success" || gpsUpdate.outcome === "failed" || gpsUpdate.outcome === "no-time");
        const sameMarker = valid && nativeGPS && gpsUpdate.source === sync &&
            type(markerMtime) === "int" && gpsUpdate.marker_mtime === markerMtime;
        const sameReceiver = valid && gpsUpdate.endpoint === gps?.source?.endpoint;
        const currentSuccess = sameMarker && gpsUpdate.outcome === "success" && hasSuccess(gpsUpdate, now);
        const fresh = currentSuccess && now - gpsUpdate.sync_uptime <= 690;

        result.clockSource = nativeGPS ? "GPS" : "Unknown";
        result.source = nativeGPS && sameMarker ? gpsUpdate.endpoint : result.clockSource;
        result.sourceDisplay = nativeGPS ? "GPS" : "Unknown";
        if (valid && (sameMarker || (!nativeGPS && sameReceiver))) {
            result.lastSync = history(gpsUpdate, now);
        }
        if (result.lastSync && !nativeGPS) result.lastSync.label = "last recorded GPS synchronization";
        if (currentSuccess) {
            result.clockUpdate = fresh ? "GPS clock update succeeded" : "Last GPS update is old";
        }
        else if (sameMarker && gpsUpdate.outcome === "failed") {
            result.clockUpdate = "GPS clock update failed";
        }
        else if (valid && sameReceiver && gpsUpdate.outcome === "no-time") {
            result.clockUpdate = "No GPS time available";
        }
        else {
            result.clockUpdate = nativeGPS ? "Native marker; update not verified" : "No verified clock update";
        }

        if (sameMarker && gpsUpdate.outcome === "failed") {
            result.state = "error";
            result.label = "ERROR · GPS";
        }
        else if (gps?.state === "error") {
            result.state = "error";
            result.label = "ERROR · GPS";
        }
        else if (gps?.state === "pending") {
            result.label = "WAITING · GPS";
        }
        else if (gps?.state === "locked") {
            result.state = fresh && sameReceiver ? "locked" : "pending";
            result.label = result.state === "locked" ? "LOCKED · GPS" : "GPS FIX";
        }
        else if (nativeGPS) {
            result.label = currentSuccess ? "LAST SYNC · GPS" : "GPS · UNVERIFIED";
        }
        result.note = result.clockUpdate + (gps ? "; " + gps.reason + "; " + gpsSource(gps) : "; receiver health unavailable");
        result.detail = "GPS receiver lock does not indicate measured system-clock accuracy.";
        return result;
    }

    if (sync) {
        result.note = "Unrecognized time source: " + sync;
        result.detail = result.note + "; current synchronization is unknown.";
    }
    return result;
}

function current(gps, files, now)
{
    files = files || fs;
    now = now === null ? clock(true)[0] : now;
    const sync = trim(files.readfile(MARKER) || "");
    const markerMtime = files.stat(MARKER)?.mtime;
    const ntp = sync === "ntp" ? readRecord(files, STATUS) : null;
    const gpsUpdate = sync === "gps" || sync === "network gps" || (!sync && gps) ?
        readRecord(files, GPS_STATUS) : null;
    const result = classify(sync, gps, ntp, now, markerMtime, gpsUpdate);
    result.sync = sync;
    return result;
}

function publish(files, path, status)
{
    const pid = files.readlink("/proc/self");
    if (type(pid) !== "string" || !match(pid, /^\d+$/)) return false;
    const pending = path + "." + pid + ".new";
    const data = sprintf("%J", status);
    if (files.writefile(pending, data) !== length(data)) {
        files.unlink(pending);
        return false;
    }
    const ok = files.rename(pending, path);
    if (!ok) files.unlink(pending);
    return ok;
}

function record(mode, endpoint, stratum, files, now, wall)
{
    files = files || fs;
    now = now === null ? clock(true)[0] : now;
    wall = wall === null ? time() : wall;
    if (mode !== "oneshot" && mode !== "daemon") return false;
    if (mode === "oneshot" ? !validEndpoint(endpoint) : endpoint !== null) return false;
    const marker = files.stat(MARKER);
    if (!marker || trim(files.readfile(MARKER) || "") !== "ntp") return false;
    return publish(files, STATUS, {
        version: 2, kind: "ntp", mode, endpoint,
        stratum: mode === "daemon" ? stratum : null,
        checked_uptime: now, observed_epoch: wall,
        sync_epoch: mode === "oneshot" ? wall : null,
        sync_uptime: mode === "oneshot" ? now : null,
        marker_mtime: marker.mtime
    });
}

function recordGps(source, endpoint, outcome, files, now, wall)
{
    files = files || fs;
    now = now === null ? clock(true)[0] : now;
    wall = wall === null ? time() : wall;
    if ((source !== "gps" && source !== "network gps") || !validEndpoint(endpoint) ||
        (outcome !== "success" && outcome !== "failed" && outcome !== "no-time")) return false;
    const previous = readRecord(files, GPS_STATUS);
    const keep = validRecord(previous, "gps", now) && previous.source === source &&
        previous.endpoint === endpoint && hasSuccess(previous, now);
    const marker = files.stat(MARKER);
    const sameMarker = marker && trim(files.readfile(MARKER) || "") === source;
    return publish(files, GPS_STATUS, {
        version: 2, kind: "gps", source, endpoint, outcome, checked_uptime: now,
        sync_epoch: outcome === "success" ? wall : keep ? previous.sync_epoch : null,
        sync_uptime: outcome === "success" ? now : keep ? previous.sync_uptime : null,
        marker_mtime: sameMarker ? marker.mtime : null
    });
}

return { STATUS, GPS_STATUS, classify, current, record, recordGps, gpsSource, escapeHtml, ageText };
