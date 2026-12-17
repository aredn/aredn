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

const uci = this.uci;
const uloop = this.uloop;

const METRICS_TIMEOUT = (3600 + 10) * 1000; // Just over an hour

function update()
{
    srv.sendtemplate("#u-internal-services", "internal-services");
}

const timer = uloop.timer(-1, _ => {
    fs.unlink("/tmp/metrics-ran");
    update();
});

srv.bus.listener("aredn.metrics", (name, event) => {
    if (event.fetched) {
        timer.set(METRICS_TIMEOUT);
        update();
    }
});

srv.bus.listener("aredn.manager.dns_monitor", (name, event) => {
    if (event.changed === "supernodes") {
        update();
    }
});

srv.bus.listener("aredn.configuration", (name, event) => {
    switch (event.changed) {
        case "aredn.@remotelog[0].url":
        case "aredn.@supernode[0].enable":
        case "aredn.@watchdog[0].enable":
        case "aredn.@wireless_watchdog[0].enable":
        case "aredn.@iperf[0].enable":
        case "aredn.@beacon[0].enable":
        case "aredn.@wan[0].ssh_access":
        case "aredn.@wan[0].web_access":
        case "aredn.@wan[0].telnet_access":
        case "aredn.@poe[0].passthrough":
        case "aredn.@usb[0].passthrough":
        case "aredn.@wan[0].mesh_to_local_wan":
        case "aredn.@wan[0].lan_dhcp_route":
        case "aredn.@wan[0].passthrough":
        case "aredn.@wan[0].monitor1":
        case "aredn.@wan[0].monitor2":
        case "setup.globals.lan_dhcp":
        case "setup.globals.wan_proto":
            update();
            break;
        default:
            break;
    }
});
