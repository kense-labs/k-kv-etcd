namespace h2;
import std;
import net;
import os;
import .crypto_tls;
// RFC 7541 Appendix B. Binary trie, negative entries encode -(symbol+1).
fn huffman(s: const u8[:], out: u8[>..]&) -> bool {
    let edges: i64[512] = [66, 1, 93, 2, 104, 3, 119, 4, 144, 5, 75, 6, 123, 7, 71, 8, 77, 9, 73, 10, 11, 13, 12, 102, -1, -37, 127, 14, 128, 15, 98, 16, -124, 17, 124, 18, 150, 19, 20, 25, 199, 21, 216, 22, 23, 162, 24, 161, -2, -136, 167, 26, 41, 27, 191, 28, 211, 29, 229, 30, 31, 45, 32, 38, 33, 35, -255, 34, -3, -4, 36, 37, -5, -6, -7, -8, 39, 52, 40, 51, -9, -12, 208, 42, 43, 165, -240, 44, -10, -143, 55, 46, 63, 47, 147, 48, -250, 49, 50, 59, -11, -14, -13, -15, 53, 54, -16, -17, -18, -19, 56, 60, 57, 58, -20, -21, -22, -24, -23, -257, 61, 62, -25, -26, -27, -28, 64, 65, -29, -30, -31, -32, 85, 67, 68, 82, 143, 69, 70, 81, -33, -38, 72, 79, -34, -35, -125, 74, -36, -63, 76, 80, -39, -43, -64, 78, -40, -44, -41, -42, -45, -60, -46, -47, 83, 90, 84, 89, -48, -52, 86, 130, 87, 88, -49, -50, -51, -98, -53, -54, 91, 92, -55, -56, -57, -58, 99, 94, 138, 95, 142, 96, 97, 103, -59, -67, -61, -97, 100, 132, 101, 129, -62, -66, -65, -92, -68, -69, 105, 112, 106, 109, 107, 108, -70, -71, -72, -73, 110, 111, -74, -75, -76, -77, 113, 116, 114, 115, -78, -79, -80, -81, 117, 118, -82, -83, -84, -85, 120, 136, 121, 122, -86, -87, -88, -90, -89, -91, 125, 155, 126, 148, -93, -196, -94, -127, -95, -126, -96, -99, 131, 135, -100, -102, 133, 134, -101, -103, -104, -105, -106, -112, 137, 141, -107, -108, 139, 140, -109, -110, -111, -113, -114, -119, -115, -118, -116, -117, 145, 146, -120, -121, -122, -123, -128, -221, -209, 149, -129, -131, 196, 151, 152, 178, 153, 158, -231, 154, -130, -133, 156, 175, 157, 204, -132, -163, 159, 160, -134, -135, -137, -147, -138, -139, 163, 164, -140, -141, -142, -144, 166, 171, -145, -146, 168, 185, 169, 173, 170, 172, -148, -150, -149, -160, -151, -152, 174, 181, -153, -156, 241, 176, 177, 188, -154, -162, 179, 183, 180, 182, -155, -157, -158, -159, -161, -164, 184, 190, -165, -170, 186, 194, 187, 189, -166, -167, -168, -173, -169, -175, -171, -174, 192, 218, 193, 234, -172, -207, 195, 203, -176, -181, 197, 235, 198, 202, -177, -178, 200, 206, 201, 205, -179, -182, -180, -210, -183, -184, -185, -195, -186, -187, 207, 210, -188, -190, 209, 215, -189, -192, -191, -197, 212, 224, 213, 222, 214, 221, -193, -194, -198, -232, 217, 243, -199, -229, 245, 219, 220, 244, -200, -208, -201, -202, 223, 228, -203, -206, 237, 225, 248, 226, -256, 227, -204, -205, -211, -214, 230, 249, 231, 239, 232, 233, -212, -213, -215, -222, -216, -226, 236, 242, -217, -218, 238, 246, -219, -220, 240, 247, -223, -224, -225, -227, -228, -230, -233, -234, -235, -236, -237, -238, -239, -241, -242, -245, -243, -244, 250, 253, 251, 252, -246, -247, -248, -249, 254, 255, -251, -252, -253, -254];
    var node = 0; var bits = 0; var ones = true;
    for b in s { for i in 8 {
        let bit = ((b as i64) >> (7 - i)) & 1;
        bits += 1; if bit == 0 { ones = false; }
        node = edges[2 * node + bit];
        if node < 0 {
            if node == -257 { return false; }
            out.push((-1 - node) as u8); node = 0; bits = 0; ones = true;
        }
    } }
    return bits <= 7 && ones;
}
fn integer(s: const u8[:], p: i64&, mask: i64) -> i64 {
    if p >= s.len { return -1; }
    var v = s[p] & mask; p += 1;
    if v < mask { return v; }
    for i in 4 {
        if p == s.len { return -1; }
        let b = s[p]; p += 1; v += ((b as i64) & 127) << (7 * i); if b < 128 { return v; }
    }
    return -1;
}
fn string_field(s: const u8[:], p: i64&, out: u8[>..]&) -> bool {
    if p >= s.len { return false; }
    let coded = s[p] >= 128; let n = integer(s, p, 127);
    if n < 0 || n > s.len - p { return false; }
    let part = s[p..p + n]; p += n;
    if coded { return huffman(part, out); }
    out.append(part); return true;
}
fn field(out: u8[>..]&, s: const u8[:]) {
    if s.len < 127 { out.push(s.len as u8); } else {
        out.push(127); var n = s.len - 127;
        while n >= 128 { out.push((128 + (n & 127)) as u8); n >>= 7; } out.push(n as u8);
    }
    out.append(s);
}
fn literal(out: u8[>..]&, name: const u8[:], value: const u8[:]) {
    out.push(0); field(out, name); field(out, value);
}
fn headers(s: const u8[:], request: bool, trailers: bool, path: const u8[:], status: i64&) -> bool {
    var p = 0; var method = false; var route = false; var scheme = false; var http = false;
    var mime = false; var te = false; var ordinary = false; var seen = false; var code: i64 = -1;
    while p < s.len {
        let tag = s[p];
        if tag >= 32 && tag < 64 { if seen || integer(s, p, 31) != 0 { return false; } continue; }
        seen = true;
        let indexed = tag >= 128; let mask = if indexed { 127 } else { if tag >= 64 { 63 } else { 15 } };
        let idx = integer(s, p, mask);
        if idx < 0 || idx > 61 || (idx == 0 && indexed) { return false; }
        var name = str(""); var val = str("");
        if idx == 0 { if !string_field(s, p, name) || name.len == 0 { return false; } }
        else if idx == 1 { name.append(":authority"); }
        else if idx <= 3 { name.append(":method"); if indexed && idx == 3 { val.append("POST"); } }
        else if idx <= 5 { name.append(":path"); }
        else if idx <= 7 { name.append(":scheme"); if indexed && idx == 6 { val.append("http"); } }
        else if idx <= 14 { name.append(":status"); if indexed && idx == 8 { val.append("200"); } }
        else if idx == 31 { name.append("content-type"); }
        else { name.append("other"); }
        if !indexed && !string_field(s, p, val) { return false; }
        if name[0] == 58 { if ordinary || trailers { return false; } } else { ordinary = true; }
        if name[..] == ":method" { if !request || method || val[..] != "POST" { return false; } method = true; }
        else if name[..] == ":scheme" { if !request || scheme || val[..] != "http" { return false; } scheme = true; }
        else if name[..] == ":path" { if !request || route || val[..] != path { return false; } route = true; }
        else if name[..] == ":status" { if request || http || val[..] != "200" { return false; } http = true; }
        else if name[..] == ":authority" { if !request { return false; } }
        else if name[0] == 58 { return false; }
        else if name[..] == "content-type" { if mime || trailers || (val[..] != "application/grpc" && val[..] != "application/grpc+proto") { return false; } mime = true; }
        else if name[..] == "te" { if !request || te || val[..] != "trailers" { return false; } te = true; }
        else if name[..] == "grpc-status" {
            if request || code >= 0 || val.len == 0 || val.len > 2 { return false; }
            code = 0; for c in val { if c < 48 || c > 57 { return false; } code = 10 * code + c - 48; }
            if code > 16 { return false; }
        }
    }
    status = code;
    if request { return method && route && scheme && te && mime; }
    if trailers { return code >= 0; }
    return http && mime;
}
fn frame(out: u8[>..]&, kind: u8, flags: u8, stream: u8, payload: const u8[:]) {
    out.push(0); out.push((payload.len >> 8) as u8); out.push((payload.len & 255) as u8);
    out.push(kind); out.push(flags); out.append("\0\0\0"); out.push(stream); out.append(payload);
}
fn deadline(ms: i64) -> i64 {
    if ms < 1 || ms > 60000 { return 0; } return clock_ns() + ms * 1000000;
}
fn timed(fd: i64, until: i64) -> bool {
    let left = until - clock_ns(); if left <= 0 || left > 60000000000 { return false; }
    let ms = ((left + 999999) / 1000000) as i32;
    return net::set_timeout(fd, ms, ms);
}
fn send(fd: i64, until: i64, data: const u8[:]) -> bool {
    var p = 0; while p < data.len {
        if !timed(fd, until) { return false; }
        let n = net::write(fd, data[p..]); if n <= 0 { return false; } p += n;
    }
    return true;
}
fn read_exact(fd: i64, until: i64, n: i64, out: u8[>..]&) -> bool {
    var left = n; while left > 0 {
        if !timed(fd, until) { return false; }
        let got = net::read(fd, out, left); if got <= 0 { return false; } left -= got;
    }
    return true;
}
fn request_bytes(path: const u8[:], packet: const u8[:], out: u8[>..]&, finish:bool=true, authority: const u8[:] = "") -> bool {
    if packet.len > 16384 || path.len > 4096 { return false; }
    out.append("PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n");
    frame(out, 4, 0, 0, "\0\x01\0\0\0\0");
    var h = str(if authority.len == 0 { "\x83\x86" } else { "\x83\x87" }); literal(h, ":path", path); literal(h, ":authority", if authority.len == 0 { "localhost" } else { authority });
    literal(h, "content-type", "application/grpc"); literal(h, "te", "trailers");
    frame(out, 1, 4, 1, h); frame(out, 0, if finish {1} else {0}, 1, packet); return true;
}
root struct Transport {
    secure: bool = false,
    channel: crypto_tls::Channel = crypto_tls::Channel { .. },
    pending: u8[>..] = [],
    pos: i64 = 0
}
fn transmit(io: Transport&, fd: i64, until: i64, data: const u8[:]) -> bool {
    if !io.secure { return send(fd, until, data); }
    var pos = 0;
    while pos < data.len {
        let end = min(pos + 16384, data.len);
        if !timed(fd, until) || !crypto_tls::send(fd, io.channel, data[pos..end]) { return false; }
        pos = end;
    }
    return true;
}
fn take(io: Transport&, fd: i64, until: i64, n: i64, out: u8[>..]&) -> bool {
    if !io.secure { return read_exact(fd, until, n, out); }
    var left = n;
    while left > 0 {
        if io.pos == io.pending.len {
            io.pending.clear(); io.pos = 0;
            if !timed(fd, until) || !crypto_tls::receive(fd, io.channel, io.pending) { return false; }
        }
        let count = min(left, io.pending.len - io.pos);
        out.append(io.pending[io.pos..io.pos+count]); io.pos += count; left -= count;
    }
    return true;
}
fn receive(fd: i64, until: i64, request: bool, path: const u8[:], limit: i64, body: u8[>..]&, code: i64&) -> i64 {
    var io = Transport { .. };
    return receive_stream(io, fd, until, request, path, limit, body, code);
}
fn receive_stream(io: Transport&, fd: i64, until: i64, request: bool, path: const u8[:], limit: i64, body: u8[>..]&, code: i64&) -> i64 {
    if request {
        var pre = str(""); if !take(io, fd, until, 24, pre) { return 7; }
        if pre[..] != "PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n" { return 8; }
        var settings = str(""); frame(settings, 4, 0, 0, "\0\x01\0\0\0\0");
        if !transmit(io, fd, until, settings) { return 7; }
    }
    var initial = false; var settings_seen = false;
    for i in 128 {
        var h = str(""); if !take(io, fd, until, 9, h) { return 7; }
        let n = (h[0] as i64) * 65536 + (h[1] as i64) * 256 + h[2];
        let kind = h[3]; let flags = h[4]; let stream = h[8];
        if n > 16384 || h[5] != 0 || h[6] != 0 || h[7] != 0 || stream > 1 { return 8; }
        var part = str(""); if !take(io, fd, until, n, part) { return 7; }
        if !settings_seen && kind != 4 { return 8; }
        if kind == 4 {
            if stream != 0 || n % 6 != 0 { return 8; }
            if (flags & 1) == 1 { if !settings_seen || n != 0 { return 8; } }
            else {
                for j in n / 6 {
                    let at = j * 6;
                    let id = (part[at] as i64) * 256 + part[at + 1];
                    var v = 0; for k in 4 { v = v * 256 + part[at + 2 + k]; }
                    if id == 2 && (!request || v > 1) { return 8; }
                    if id == 4 && (v > 2147483647 || (request && v < 16384)) { return 8; }
                    if id == 5 && (v < 16384 || v > 16777215) { return 8; }
                }
                settings_seen = true;
                var ack = str(""); frame(ack, 4, 1, 0, ""); if !transmit(io, fd, until, ack) { return 7; }
            }
        } else if kind == 6 {
            if stream != 0 || n != 8 { return 8; }
            if (flags & 1) == 0 { var pong = str(""); frame(pong, 6, 1, 0, part); if !transmit(io, fd, until, pong) { return 7; } }
        } else if kind == 8 { if n != 4 || ((part[0] & 127) == 0 && part[1] == 0 && part[2] == 0 && part[3] == 0) { return 8; } }
        else if kind == 1 {
            if stream != 1 || (flags & 4) == 0 || (flags & 40) != 0 || (initial && request) { return 8; }
            if !headers(part, request, initial, path, code) { return 8; }
            if (flags & 1) != 0 { if request || code < 0 { return 8; } return 0; }
            if initial || code >= 0 { return 8; } initial = true;
        } else if kind == 0 {
            if !initial || stream != 1 || (flags & 8) != 0 { return 8; }
            if body.len + n > limit + 5 { return 3; }
            body.append(part);
            if (flags & 1) != 0 { if request { return 0; } return 8; }
        } else if kind < 10 { return 8; }
    }
    return 8;
}
