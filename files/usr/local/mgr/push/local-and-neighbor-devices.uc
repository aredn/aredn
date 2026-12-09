/*
 * Part of AREDN® -- Used for creating Amateur Radio Emergency Data Networks
 * Copyright (C) 2026 Tim Wilkinson
 * See Contributors file for additional contributors
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation version 3 of the License.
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

const lqm = this.lqm;

srv.bus.listener("aredn.manager.lqm", (name, event) => {
    if (event.updated && srv.isopen()) {
        lqm.reset();
        srv.sendtemplate("#u-local-and-neighbor-devices", "local-and-neighbor-devices");
        const trackers = lqm.get().trackers;
        for (let mac in trackers) {
            const to = `/nd?mac=${mac}`;
            if (srv.isopen(to)) {
                const n = trackers[mac];
                const amac = replace(mac, ":", "-");
                srv.sendtemplate(`#u-neighbor-device-stats-${amac}`, "neighbor-device-stats", { inner: mac }, to);
                srv.sendtemplate(`#u-neighbor-map-${amac}`, "neighbor-map", { inner: { lat: n.lat, lon: n.lon } }, to);
            }
        }
    }
});

srv.bus.listener("aredn.manager.snrlog", (name, event) => {
    const mac = event.changed || event.deleted;
    if (srv.isopen() && mac) {
        const to = `/nd?mac=${mac}`;
        if (srv.isopen(to)) {
            srv.sendtemplate(`#u-neighbor-chart-${replace(mac, ":", "-")}`, "neighbor-chart", { inner: mac }, to);
        }
    }
});
