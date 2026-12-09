#!/usr/bin/ucode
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

import * as config from "/app/config.uc";

// Need these locally for callbacks (scope is a mess)
const fs = this.fs;
const digest = this.digest;
const struct = this.struct;
const uloop = this.uloop;
const socket = this.socket;
const uci = this.uci;

function DEBUG0() {}
function DEBUG1() {}

const PORT = 81;

const PING_INTERVAL = 30 * 1000;

const MAGIC_KEY = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11";

const S_HTTPHEADER = 0;
const S_MSGRECV = 1;

const OP_TEXT = 1;
const OP_BINARY = 2;
const OP_PING = 9;
const OP_PONG = 10;
const FIN = 128;

let s = null;
const allhandles = [];
const states = {};
let clientid = 1;
let timer = null;
let contenthashes = {};
let bus = null;

global.srv = {
    config: config
};

const utilMethods =
{
    ceil: function(v)
    {
        const iv = int(v);
        return iv == v ? iv : iv + 1;
    },

    round: function(v)
    {
        return int(v + 0.5);
    },

    floor: function(v)
    {
        return int(v);
    }
};

function close(handle)
{
    const i = index(allhandles, handle);
    if (i > 0) {
        splice(allhandles, i, 1);
    }
    if (states[handle]) {
        const path = states[handle].path;
        states[handle].ul.delete();
        delete states[handle];
        let count = 0;
        for (let cs in states) {
            if (states[cs].path === path) {
                count++;
            }
        }
        if (count === 0) {
            bus.event("aredn.manager.web_push", { closed: path });
        }
    }
    handle.close();
}

function decode(state)
{
    const messages = [];
    for (;;) {
        if (length(state.incoming) < 6) {
            break;
        }
        else {
            let mask;
            let off;
            const opcode = ord(state.incoming, 0);
            let len = ord(state.incoming, 1) & 127;
            if (len === 126) {
                if (length(state.incoming) >= 8) {
                    len = struct.unpack(">H", state.incoming, 2)[0];
                    mask = struct.unpack("<I", state.incoming, 4)[0];
                    mask = (mask << 32) | mask;
                    off = 8;
                }
                else {
                    len = -1;
                }
            }
            else if (len === 127) {
                if (length(state.incoming) >= 14) {
                    len = struct.unpack(">Q", state.incoming, 2)[0];
                    mask = struct.unpack("<I", state.incoming, 10)[0];
                    mask = (mask << 32) | mask;
                    off = 14;
                }
                else {
                    len = -1;
                }
            }
            else {
                mask = struct.unpack("<I", state.incoming, 2)[0];
                mask = (mask << 32) | mask;
                off = 6;
            }
            if (len >= 0 && off + len <= length(state.incoming)) {
                const buf = struct.buffer(substr(state.incoming, off, len));
                const rlen = int(len / 8);
                for (let i = 0; i < rlen; i++) {
                    const v = buf.get("<Q") ^ mask;
                    buf.pos(buf.pos() - 8);
                    buf.put("<Q", v);
                }
                for (let i = rlen * 8; i < len; i++) {
                    const v = buf.get("B") ^ ((mask >> (8 * (i & 3))) & 255);
                    buf.pos(buf.pos() - 1);
                    buf.put("B", v);
                }
                state.msg += buf.pull();
                state.incoming = substr(state.incoming, off + len);
                if (opcode & 15) {
                    state.opcode = opcode & 15;
                }
                if (opcode & 128) {
                    switch (state.opcode) {
                        case OP_TEXT:
                            push(messages, { text: state.msg, socket: state.id });
                            break;
                        case OP_BINARY:
                            push(messages, { binary: state.msg, socket: state.id });
                            break;
                        case OP_PING:
                            const reply = substr(state.msg, 0, 125);
                            state.s.send(struct.pack("2B", FIN | OP_PONG, length(reply)) + reply);
                            break;
                        default:
                            break;
                    }
                    state.opcode = 0;
                    state.msg = "";
                }
            }
            else {
                break;
            }
        }
    }
    return messages;
}

function encodeHeader(msg)
{
    const l = length(msg);
    if (l < 126) {
        return struct.pack(">BB", FIN | OP_TEXT, l);
    }
    else if (l < 65536) {
        return struct.pack(">BBH", FIN | OP_TEXT, 126, l);
    }
    else {
        return struct.pack(">BBQ", FIN | OP_TEXT, 127, l);
    }
}

function auth(headers)
{
    if (!config.authenable) {
        return true;
    }
    for (let i = 0; i < length(headers); i++) {
        const kv = split(headers[i], ": ");
        if (lc(kv[0]) === "cookie") {
            const ca = split(kv[1], ";");
            for (let j = 0; j < length(ca); j++) {
                const cookie = trim(ca[j]);
                if (index(cookie, "authV1=") === 0) {
                    let key = null;
                    const f = fs.open("/etc/shadow");
                    if (f) {
                        for (let l = f.read("line"); length(l); l = f.read("line")) {
                            if (index(l, "root:") === 0) {
                                key = trim(l);
                                break;
                            }
                        }
                        f.close();
                    }
                    return (key == b64dec(substr(cookie, 7)) ? true : false);
                }
            }
            break;
        }
    }
    return false;
}

function read(ns)
{
    const state = states[ns];
    if (!state) {
        return [];
    }
    switch (state.state) {
        case S_HTTPHEADER:
        {
            const data = ns.recv();
            if (!data || length(data) === 0) {
                close(ns);
                return [];
            }
            state.incoming += data;
            const i = index(state.incoming, "\r\n\r\n");
            if (i !== -1) {
                let key = null;
                let agent = "";
                const lines = split(substr(state.incoming, 0, i), "\r\n");
                state.path = split(lines[0], " ")?.[1] || "/";
                if (auth(lines)) {
                    for (let l = 0; l < length(lines); l++) {
                        const line = lines[l];
                        const kv = split(line, ": ");
                        const k = lc(kv[0]);
                        switch (k) {
                            case "sec-websocket-key":
                                key = kv[1];
                                break;
                            case "user-agent":
                                agent = kv[1];
                                break;
                            default:
                                break;
                        }
                    }
                }
                else {
                    DEBUG0("Bad or missing authentication.\n");
                    ns.send("HTTP/1.1 400 Bad authentication\r\n");
                }
                if (!key) {
                    close(ns);
                }
                else {
                    const digestv = b64enc(hexdec(digest.sha1(`${key}${MAGIC_KEY}`)));
                    ns.send(`HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: ${digestv}\r\n\r\n`);
                    state.state = S_MSGRECV;
                    state.incoming = substr(state.incoming, i + 4);
                    let count = 0;
                    for (let cs in states) {
                        if (states[cs].path === state.path) {
                            count++;
                        }
                    }
                    if (count === 1) {
                        bus.event("aredn.manager.web_push", { opened: state.path });
                    }
                    return [ { text: '{"cmd":"connected","agent":"' + agent + '"}', socket: state.id }, ...decode(state) ];
                }
            }
            break;
        }
        case S_MSGRECV:
        {
            const data = ns.recv();
            if (!data || length(data) === 0) {
                close(ns);
                return;
            }
            state.incoming += data;
            return decode(state);
        }
        default:
            break;
    }
    return [];
}

function send(to, msg)
{
    const hdr = encodeHeader(msg);
    for (let ns in states) {
        if (!to || states[ns].path === to) {
            const r = states[ns].s.sendmsg([ hdr, msg ]);
            if (r === null) {
                DEBUG1("websocket:send error: %s\n", socket.error());
                close(states[ns].s);
            }
        }
    }
}

function accept()
{
    const ns = s.accept();
    if (ns) {
        push(allhandles, ns);
        states[ns] = {
            id: clientid++,
            state: S_HTTPHEADER,
            s: ns,
            incoming: "",
            msg: "",
            opcode: 0,
            path: "",
            ul: uloop.handle(ns, _ => {
                read(ns);
            }, uloop.ULOOP_READ)
        };
        // Clear the content cache whenever we get a new connection. This helps ensure
        // new connections dont miss updates.
        contenthashes = {};
    }
    return [];
}

function ping()
{
    const ping = struct.pack("2B", FIN | OP_PING, 0);
    for (let i = 1; i < length(allhandles); i++) {
        const r = allhandles[i].send(ping);
        if (r === null) {
            DEBUG1("websocket:ping error: %s\n", socket.error());
            close(allhandles[i]);
        }
    }
}

function setup()
{
    // Setup websocket to accept requests
    s = socket.create(socket.AF_INET, socket.SOCK_STREAM, 0);
    s.setopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1);
    s.bind({
        port: PORT
    });
    s.listen();
    push(allhandles, s);
    uloop.handle(s, accept, uloop.ULOOP_READ);
    timer = uloop.timer(PING_INTERVAL, _ => {
        ping();
        timer.set(PING_INTERVAL);
    });

    // Setup ubus connection
    bus = ubus.connect();
    srv.bus = bus;

    // Make sure everyone can send.
    srv.send = (msg, to) => {
        send(to ?? "/", sprintf("%J", msg));
    };
    srv.sendcontent = (target, content, to) => {
        const hash = digest.sha1(content);
        if (hash !== contenthashes[target]) {
            contenthashes[target] = hash;
            send(to ?? "/", sprintf("%J", {
                target: target,
                content: content,
                swap: "innerMorph"
            }));
        }
    };
    srv.isopen = (to) =>
    {
        if (length(allhandles) <= 1) {
            return false;
        }
        if (!to) {
            return true;
        }
        for (let ns in states) {
            if (states[ns].path === to) {
                return true;
            }
        }
        return false;
    };
    const scope = proto({
        log: log,
        fs: fs,
        uci: uci,
        socket: socket,
        math: math,
        uloop: uloop,
        nl80211: nl80211,
        rtnl: rtnl,
        struct: struct,
        digest: digest,
        configuration: configuration,
        hardware: hardware,
        babel: babel,
        radios: radios,
        network: network,
        lqm: lqm,
        services: services,
        units: units,
        util: utilMethods,
        messages: messages,
        mesh: mesh,
        srv: srv,
        ubus: bus,
        auth: { isAdmin: true },
        request: {}
    }, global);
    srv.sendtemplate = (target, templatename, xscope, to) => {
        if (length(allhandles) > 1) {
            xscope = xscope ?? {};
            xscope.uci = uci.cursor();
            xscope.uciMesh = uci.cursor("/etc/config.mesh");
            scope.configuration.reset();
            xscope = proto(xscope, scope);
            srv.sendcontent(target, render(call, loadfile(`${config.application}/partial/${templatename}.ut`, { raw_mode: false }), null, xscope), to);
        }
    };

    // Load services
    for (let srv in sort(fs.glob("/usr/local/mgr/push/*.uc"))) {
        call(loadfile(srv, { raw_mode: true }), scope, scope);
    }
}

setup();

onShutdown(_ => {
    for (let i = 1; i < length(allhandles); i++) {
        close(allhandles[i]);
    }
    bus.disconnect();
});

return waitForTicks();
