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
const messages = this.messages;

function update()
{
    const inner = {
        msgs: messages.getMessages(),
        todos: messages.getToDos(),
        alerts: messages.getAlerts()
    };
    if (length(inner.msgs) || length(inner.todos) || length(inner.alerts)) {
        srv.sendtemplate("#u-messages", "messages", { inner });
    }
    else {
        srv.sendcontent("#u-messages", "<span></span>");
    }
}

srv.bus.listener("aredn.package", (name, event) => {
    if (event.reinstalled || event.changed) {
        update();
    }
});
srv.bus.listener("aredn.message", (name, event) => {
    if (event.updated) {
        update();
    }
});
srv.bus.listener("aredn.configuration", (name, event) => {
    switch (event.changed) {
        case "aredn.@location[0].lat":
        case "aredn.@location[0].lon":
        case "aredn.@location[0].azimuth":
        case "aredn.@location[0].antenna":
            update();
            break;
        default:
            break;
    }
});
