namespace etcd_rpc;
import std;
import .h2;
import net;
struct Call { phase: i64 = 0, limit: i64 = 0, status: i64 = -1 }
fn grpc_diagnostic(rc: i64) -> const u8[:] {
    if rc == 7 { return "socket closed or timed out"; } if rc == 8 { return "unsupported or malformed HTTP/2 stream"; } if rc == 0 { return "ok"; } if rc == 1 { return "invalid service path or limit"; } if rc == 2 { return "call inactive or already used"; } if rc == 3 { return "message exceeds limit"; } if rc == 4 { return "expected one uncompressed message"; } if rc == 5 { return "invalid grpc-status"; } return "remote error";
}
fn valid_path(path: const u8[:]) -> bool {
    if path.len < 4 || path[0] != 47 { return false; }
    var method = false; var begin = true;
    for j in path.len - 1 {
        let c = path[j + 1];
        if c == 47 || c == 46 {
            if begin || method { return false; } if c == 47 { method = true; } begin = true;
        } else {
            if !(c == 95 || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || (!begin && c >= 48 && c <= 57)) { return false; } begin = false;
        }
    }
    return method && !begin;
}
fn cancel(call: Call&) -> bool {
    if call.phase != 1 { return false; } call.phase = 3; call.status = 1; return true;
}
fn encode(msg: const u8[:], limit: i64, out: u8[>..]&) -> i64 {
    if msg.len > 4294967295 || msg.len > limit { return 3; }
    var packet = str(""); packet.push(0);
    for i in 4 { packet.push(((msg.len >> (24 - 8 * i)) & 255) as u8); }
    packet.append(msg); out.append(packet); return 0;
}
fn decode(packet: const u8[:], limit: i64, out: u8[>..]&) -> i64 {
    if packet.len < 5 || packet[0] != 0 { return 4; }
    var size: i64 = 0; for j in 4 { size = size * 256 + packet[j + 1]; }
    if size > limit { return 3; }
    if packet.len - 5 != size { return 4; }
    out.append(packet[5..]); return 0;
}
fn invoke_method(call: Call&, path: const u8[:], input: const u8[:], limit: i64, out: u8[>..]&) -> i64 {
    if call.phase != 0 { return 2; }
    if limit < 0 || limit > 4294967295 || !valid_path(path) { return 1; }
    let rc = encode(input, limit, out);
    if rc == 0 { call.phase = 1; call.limit = limit; }
    return rc;
}
fn finish(call: Call&, input: const u8[:], status: i64, out: u8[>..]&) -> i64 {
    if call.phase != 1 { return 2; }
    if status < 0 || status > 16 { return 5; }
    if status != 0 { call.phase = 2; call.status = status; return 6; }
    let rc = decode(input, call.limit, out);
    if rc == 0 { call.phase = 2; call.status = 0; }
    return rc;
}
// One fresh plaintext connection per call. The caller owns fd.
fn start_h2(c: Call&, fd: i64, path: const u8[:], input: const u8[:], limit: i64, until: i64) -> i64 {
    if limit > 65530 || path.len > 4096 || input.len > 16379 { return 3; }
    var packet = str(""); var next = c;
    let rc = invoke_method(next, path, input, limit, packet); if rc != 0 { return rc; }
    var wire = str(""); if !h2::request_bytes(path, packet, wire) { return 3; }
    if !h2::send(fd, until, wire) { return 7; } c = next; return 0;
}
fn end_h2(c: Call&, fd: i64, until: i64, out: u8[>..]&) -> i64 {
    if c.phase != 1 { return 2; }
    var packet = str(""); var status: i64 = -1;
    let rc = h2::receive(fd, until, false, "", c.limit, packet, status); if rc != 0 { return rc; }
    return finish(c, packet, status, out);
}
fn unary(fd: i64, path: const u8[:], input: const u8[:], limit: i64, ms: i64, out: u8[>..]&, status: i64&) -> i64 {
    let until = h2::deadline(ms); if until == 0 { return 1; }
    var c = Call { .. }; let rc = start_h2(c, fd, path, input, limit, until); if rc != 0 { return rc; }
    let result = end_h2(c, fd, until, out); if c.phase == 2 { status = c.status; } return result;
}
// Timeout starts after the standard library connects.
fn unix_unary(socket: const u8[:], path: const u8[:], input: const u8[:], limit: i64, ms: i64, out: u8[>..]&, status: i64&) -> i64 {
    if socket.len == 0 || socket[0] != 47 || socket.len > 103 || contains(socket, 0) || ms < 1 || ms > 60000 { return 1; }
    let fd = net::connect_unix(socket); if fd <= 0 { return 7; } defer net::close(fd);
    return unary(fd, path, input, limit, ms, out, status);
}
