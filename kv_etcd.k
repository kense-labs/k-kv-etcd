namespace kv_etcd;
import std;
import net;
import os;
import .internal.etcd_atomic;
import .internal.etcd_uuid;
import .internal.etcd_sha;
import .internal.crypto_tls;
import .internal.etcd_rpc;
import .internal.h2;
import .internal.codec_protobuf;
struct Cursor { revision: i64 = 0, exists: bool = false }
fn etcd_diagnostic(code: i64) -> const u8[:] {
    if code == 14 { return "invalid member name"; } if code == 15 { return "member name storage error"; } if code == 16 { return "member name writer busy"; } if code == 17 { return "UUID generation failed"; }
    if code == 13 { return "lease missing or renewal deadline passed"; }
    if code == 10 { return "incomplete or inconsistent snapshot"; } if code == 11 { return "snapshot checksum mismatch"; } if code == 12 { return "snapshot publication failed"; }
    if code == 0 { return "ok"; } if code == 1 { return "bad request or protobuf"; } if code == 2 { return "wrong watch, key or cluster"; } if code == 3 { return "canceled or compacted"; } if code == 4 { return "fragment requires reassembly"; } if code == 5 { return "stale revision"; } if code == 6 { return "RPC failed, reconcile before retry"; } if code == 7 { return "comparison failed"; } return "watch closed or malformed";
}
fn fields(s: const u8[:], out: codec_protobuf::Field[>..]&) -> bool {
    var pos = 0; if codec_protobuf::parse_message(s, 0, out, pos) != 0 { return false; }
    var seen: i64 = 0;
    for f in out { if f.number < 11 { let bit = 1 << f.number; if (seen & bit) != 0 { return false; } seen |= bit; } }
    return true;
}
struct Change { revision: i64 = 0, present: bool = false, start: i64 = 0, end: i64 = 0, key: i64 = 0, stop: i64 = 0 }
fn decode_change(key: const u8[:], s: const u8[:], f: codec_protobuf::Field, out: Change&, prefix: bool = false) -> i64 {
    if f.wire != 2 || f.payload < 0 || f.payload > f.stop || f.stop > s.len { return 1; }
    let event = s[f.payload..f.stop]; var ev: codec_protobuf::Field[>..] = []; if !fields(event, ev) { return 1; }
    var removed = false; var revision: i64 = 0; var matched = false; var start = 0; var end = 0;
    var first = 0; var stop = 0;
    for item in ev {
        if item.number == 1 { if item.wire != 0 || item.bits > 1 { return 1; } removed = item.bits == 1; }
        if item.number == 2 {
            if item.wire != 2 { return 1; }
            let kv = event[item.payload..item.stop]; var parts: codec_protobuf::Field[>..] = []; if !fields(kv, parts) { return 1; }
            for part in parts {
                if part.number == 1 {
                    if part.wire != 2 || part.stop - part.payload > 4096 { return 1; }
                    first = f.payload + item.payload + part.payload; stop = f.payload + item.payload + part.stop;
                    matched = if prefix { stop - first >= key.len && s[first..first + key.len] == key } else { s[first..stop] == key };
                }
                if part.number == 3 { if part.wire != 0 || part.bits > 9223372036854775807 { return 1; } revision = part.bits as i64; }
                if part.number == 5 { if part.wire != 2 { return 1; } start = f.payload + item.payload + part.payload; end = f.payload + item.payload + part.stop; }
            }
        }
    }
    if !matched { return 2; }
    out = Change { revision, !removed, start, end, first, stop }; return 0;
}
fn watch_key(key: const u8[:], id: i64, s: const u8[:], cursor: Cursor&, value: u8[>..]&) -> i64 {
    if key.len == 0 || id < 0 || cursor.revision < 0 || s.len > 4194304 { return 1; }
    var response: codec_protobuf::Field[>..] = []; if !fields(s, response) { return 1; }
    var watch:    i64                        = 0; var next = cursor.revision; var present = cursor.exists;
    var start = 0; var end = 0;
    for f in response {
        if f.number == 2 || f.number == 3 || f.number == 4 || f.number == 5 || f.number == 7 {
            if f.wire != 0 { return 1; }
            if f.number == 2 { if f.bits > 9223372036854775807 { return 1; } watch = f.bits as i64; }
            if (f.number == 4 || f.number == 5) && f.bits != 0 { return 3; }
            if f.number == 7 && f.bits != 0 { return 4; }
        }
        if f.number == 11 {
            var change = Change { .. }; let rc = decode_change(key, s, f, change); if rc != 0 { return rc; }
            let revision = change.revision; start = change.start; end = change.end;
            if revision <= next { return 5; }
            next = revision; present = change.present;
        }
    }
    if watch != id { return 2; }
    if next != cursor.revision {
        var copy = str(""); if present { copy.append(s[start..end]); }
        value.clear(); value.append(copy); cursor = Cursor { next, present };
    }
    return 0;
}

fn blob(dst: u8[>..]&, tag: u8, bytes: const u8[:]) {
    dst.push(tag); codec_protobuf::put(dst, bytes.len as u64); dst.append(bytes);
}
fn rpc(fd: i64, method: const u8[:], input: const u8[:], ms: i64, reply: u8[>..]&) -> i64 {
    if fd <= 0 || ms < 1 || ms > 60000 || input.len > 16379 { return 1; }
    var status: i64 = -1;
    let rc = etcd_rpc::unary(fd, str("/etcdserverpb.KV/", method), input, 65530, ms, reply, status);
    if rc != 0 || status != 0 { return 6; } return 0;
}
fn header_revision(data: const u8[:]) -> i64 {
    var fs: codec_protobuf::Field[>..] = [];
    if !fields(data, fs) { return 0; }
    for f in fs { if f.number == 3 && f.wire == 0 && f.bits <= 9223372036854775807 { return f.bits as i64; } }
    return 0;
}
// Entries reference byte offsets in the matching caller-owned response.
struct Entry { key: i64 = 0, key_end: i64 = 0, value: i64 = 0, value_end: i64 = 0, modified: i64 = 0 }
fn less(a: const u8[:], b: const u8[:]) -> bool {
    for i in a.len {
        if i >= b.len { return false; }
        if a[i] != b[i] { return a[i] < b[i]; }
    }
    return a.len < b.len;
}
fn decode_range(key: const u8[:], end: const u8[:], raw: const u8[:], rows: Entry[>..]&, revision: i64&) -> i64 {
    var meta = PageMeta { .. };
    return decode_page(key, end, raw, rows, revision, meta, 0);
}
struct PageMeta { id: Identity = Identity { .. }, total: i64 = 0, more: bool = false }
fn decode_page(key: const u8[:], end: const u8[:], raw: const u8[:], rows: Entry[>..]&, revision: i64&, meta: PageMeta&, limit: i64) -> i64 {
    let unbounded = limit > 0 && end == "\0";
    var result = PageMeta { .. };
    if key.len == 0 || (end.len != 0 && !unbounded && !less(key, end)) || raw.len > 65530 { return 1; }
    var fs: codec_protobuf::Field[>..] = []; var offset = 0;
    if codec_protobuf::parse_message(raw, 0, fs, offset) != 0 { return 1; }
    var pending: Entry[>..] = []; var rv = 0; var count = 0; var counted = false; var more = false;
    for f in fs {
        if f.number == 1 {
            if f.wire != 2 || rv != 0 { return 1; }
            if limit > 0 && !parse_identity(raw[f.payload..f.stop], result.id) { return 1; }
            rv = header_revision(raw[f.payload..f.stop]); if rv <= 0 { return 1; }
        } else if f.number == 2 {
            if f.wire != 2 || pending.len >= 256 { return 1; }
            var parts: codec_protobuf::Field[>..] = [];
            if !fields(raw[f.payload..f.stop], parts) { return 1; }
            var record = Entry { .. };
            for part in parts {
                if part.number == 1 {
                    if part.wire != 2 || part.payload == part.stop { return 1; }
                    record.key = f.payload + part.payload; record.key_end = f.payload + part.stop;
                } else if part.number == 3 {
                    if part.wire != 0 || part.bits > 9223372036854775807 { return 1; }
                    record.modified = part.bits as i64;
                } else if part.number == 5 {
                    if part.wire != 2 { return 1; }
                    record.value = f.payload + part.payload; record.value_end = f.payload + part.stop;
                }
            }
            if record.key == 0 || record.modified <= 0 { return 1; }
            let actual = raw[record.key..record.key_end];
            if end.len == 0 { if actual != key { return 2; } }
            else if less(actual, key) || (!unbounded && !less(actual, end)) { return 2; }
            if pending.len > 0 {
                let prev = pending[pending.len - 1];
                if !less(raw[prev.key..prev.key_end], actual) { return 1; }
            }
            pending.push(record);
        } else if f.number == 3 {
            if more || f.wire != 0 || f.bits > 1 { return 1; } more = true; result.more = f.bits == 1;
        } else if f.number == 4 {
            if counted || f.wire != 0 || f.bits > 9223372036854775807 { return 1; }
            count = f.bits as i64; counted = true;
        }
    }
    if rv <= 0 { return 1; }
    if result.more {
        if limit <= 0 || pending.len != limit || count <= pending.len { return 1; }
    } else if count != pending.len || (limit > 0 && count > limit) { return 1; }
    if rv < revision { return 5; }
    for record in pending { if record.modified > rv { return 1; } }
    result.total = count; meta = result;
    rows.clear(); rows.append(pending); revision = rv; return 0;
}
fn scan(fd: i64, key: const u8[:], end: const u8[:], ms: i64, rows: Entry[>..]&, raw: u8[>..]&, revision: i64&) -> i64 {
    if key.len == 0 || key.len > 4096 || end.len > 4096 || (end.len > 0 && !less(key, end)) { return 1; }
    var input = str(""); blob(input, 10, key); if end.len > 0 { blob(input, 18, end); }
    if end.len > 0 { input.append("\x18\x80\x02"); }
    var reply = str(""); let rc = rpc(fd, "Range", input, ms, reply); if rc != 0 { return rc; }
    let status = decode_range(key, end, reply, rows, revision); if status != 0 { return status; }
    raw.clear(); raw.append(reply); return 0;
}
fn mutation(fd: i64, method: const u8[:], input: const u8[:], ms: i64, revision: i64&) -> i64 {
    var reply = str(""); let rc = rpc(fd, method, input, ms, reply); if rc != 0 { return rc; }
    var fs: codec_protobuf::Field[>..] = []; var off = 0;
    if codec_protobuf::parse_message(reply, 0, fs, off) != 0 { return 1; }
    var rv = 0; var success = false; var flag = false; var writes = 0;
    for f in fs {
        if f.number == 1 {
            if rv != 0 || f.wire != 2 { return 1; }
            rv = header_revision(reply[f.payload..f.stop]); if rv == 0 { return 1; }
        } else if method == "Txn" && f.number == 2 {
            if flag || f.wire != 0 || f.bits > 1 { return 1; }
            flag = true; success = f.bits == 1;
        } else if method == "Txn" && f.number == 3 {
            var op: codec_protobuf::Field[>..] = [];
            if f.wire != 2 || !fields(reply[f.payload..f.stop], op) || op.len != 1 || op[0].number != 2 || op[0].wire != 2 { return 1; }
            writes += 1;
        }
    }
    if rv == 0 { return 1; } if rv < revision { return 5; }
    if method == "Txn" {
        if !success { return if writes == 0 { 7 } else { 1 }; }
        if writes != 2 { return 1; }
    }
    revision = rv; return 0;
}
fn put_key(fd: i64, key: const u8[:], value: const u8[:], ms: i64, revision: i64&) -> i64 {
    if key.len == 0 || key.len > 4096 || value.len > 16370 { return 1; }
    var msg = str(""); blob(msg, 10, key); blob(msg, 18, value); return mutation(fd, "Put", msg, ms, revision);
}
fn delete_key(fd: i64, key: const u8[:], ms: i64, revision: i64&) -> i64 {
    if key.len == 0 || key.len > 4096 { return 1; }
    var msg = str(""); blob(msg, 10, key); return mutation(fd, "DeleteRange", msg, ms, revision);
}
fn compact(fd: i64, through: i64, ms: i64, revision: i64&) -> i64 {
    if through < 1 { return 1; }
    var msg = str("\x08"); codec_protobuf::put(msg, through as u64); return mutation(fd, "Compact", msg, ms, revision);
}
fn write_op(dst: u8[>..]&, key: const u8[:], value: const u8[:]) {
    var put = str(""); blob(put, 10, key); blob(put, 18, value);
    var op = str(""); blob(op, 18, put); blob(dst, 18, op);
}
fn compare_pair(fd: i64, key: const u8[:], expected: i64, value: const u8[:], other: const u8[:], second: const u8[:], ms: i64, revision: i64&) -> i64 {
    if key.len == 0 || key.len > 4096 || other.len == 0 || other.len > 4096 || key == other || expected < 0 || value.len > 16370 || second.len > 16370 { return 1; }
    var compare = str("\x10\x02"); blob(compare, 26, key); compare.push(48); codec_protobuf::put(compare, expected as u64);
    var msg = str(""); blob(msg, 10, compare); write_op(msg, key, value); write_op(msg, other, second);
    return mutation(fd, "Txn", msg, ms, revision);
}

// One live bidirectional Watch stream per fresh, caller-owned connection.
// On any nonzero return discard the stream and close its socket.
struct Watch {
    fd:        i64  = 0, key: u8[..4096] = "", settings: bool = false, headers: bool = false, created: bool = false,
    compacted: i64  = 0,
    account:   bool = false, connection: i64 = 65535, window: i64 = 65535, initial: i64 = 65535,
}
fn start_watch(fd: i64, key: const u8[:], from: i64, ms: i64, w: Watch&) -> i64 {
    let until = h2::deadline(ms);
    if fd <= 0 || key.len == 0 || key.len > 4096 || from < 1 || until == 0 || w.fd != 0 { return 1; }
    var create = str(""); blob(create, 10, key); create.push(24); codec_protobuf::put(create, from as u64);
    create.append("\x38\x01");
    var request = str(""); blob(request, 10, create); var packet = str(""); var wire = str("");
    if etcd_rpc::encode(request, 16379, packet) != 0 || !h2::request_bytes("/etcdserverpb.Watch/Watch", packet, wire, false) { return 1; }
    if !h2::send(fd, until, wire) { return 6; }
    w = Watch { fd, key, .. }; return 0;
}
fn read_frame(w: Watch&, until: i64, pending: u8[>..]&, snapshot: bool = false) -> i64 {
    var io = h2::Transport { .. };
    return stream_frame(io, w, until, pending, snapshot);
}
fn stream_frame(io: h2::Transport&, w: Watch&, until: i64, pending: u8[>..]&, snapshot: bool) -> i64 {
    var h = str(""); if !h2::take(io, w.fd, until, 9, h) { return 6; }
    let n = (h[0] as i64) * 65536 + (h[1] as i64) * 256 + h[2];
    let kind = h[3]; let flags = h[4]; let stream = h[8];
    if n > 16384 || h[5] != 0 || h[6] != 0 || h[7] != 0 || stream > 1 || (!w.settings && kind != 4) { return 8; }
    var data = str(""); if !h2::take(io, w.fd, until, n, data) { return 6; }
    var ack = str("");
    if kind == 4 {
        if stream != 0 || n % 6 != 0 { return 8; }
        if (flags & 1) != 0 { return if w.settings && n == 0 { 0 } else { 8 }; }
        for j in n / 6 {
            let pos = j * 6; let id = (data[pos] as i64) * 256 + data[pos + 1];
            var v = 0; for k in 4 { v = v * 256 + data[pos + 2 + k]; }
            if id == 2 || (id == 4 && v > 2147483647) || (id == 5 && (v < 16384 || v > 16777215)) { return 8; }
            if w.account && id == 4 {
                if w.window + v - w.initial > 2147483647 { return 8; }
                w.window += v - w.initial; w.initial = v;
            }
        }
        h2::frame(ack, 4, 1, 0, ""); w.settings = true;
    } else if kind == 6 {
        if stream != 0 || n != 8 { return 8; }
        if (flags & 1) == 0 { h2::frame(ack, 6, 1, 0, data); }
    } else if kind == 8 {
        if n != 4 || ((data[0] & 127) == 0 && data[1] == 0 && data[2] == 0 && data[3] == 0) { return 8; }
        if w.account {
            var inc = (data[0] & 127) as i64; for j in 1..4 { inc = inc * 256 + data[j]; }
            if stream == 0 { w.connection += inc; } else { w.window += inc; }
            if w.connection > 2147483647 || w.window > 2147483647 { return 8; }
        }
    } else if kind == 1 {
        var status: i64 = -1;
        if snapshot && w.headers && stream == 1 && flags == 5 {
            if !h2::headers(data, false, true, "", status) || status != 0 { return 6; }
            return 9;
        }
        if w.headers || stream != 1 || flags != 4 || !h2::headers(data, false, false, "", status) || status >= 0 { return 8; }
        w.headers = true;
    } else if kind == 0 {
        if !w.headers || stream != 1 || flags != 0 { return 8; }
        pending.append(data);
        if n > 0 {
            var credit = str("\0\0"); credit.push((n >> 8) as u8); credit.push((n & 255) as u8);
            h2::frame(ack, 8, 0, 0, credit); h2::frame(ack, 8, 0, 1, credit);
        }
    } else if kind < 10 { return 8; }
    if ack.len > 0 && !h2::transmit(io, w.fd, until, ack) { return 6; }
    return 0;
}
fn consume_watch(w: Watch&, message: const u8[:], cursor: Cursor&, value: u8[>..]&) -> i64 {
    var fs: codec_protobuf::Field[>..] = []; if !fields(message, fs) { return 1; }
    var created = false; var event = false; var compacted = 0; var canceled = false; var matched = false;
    for f in fs {
        if f.number == 2 { matched = f.wire == 0 && f.bits == 1; }
        if f.number == 3 || f.number == 4 {
            if f.wire != 0 || f.bits > 1 { return 1; }
            if f.number == 3 { created = f.bits == 1; } else { canceled = f.bits == 1; }
        }
        if f.number == 5 { if f.wire != 0 || f.bits > 9223372036854775807 { return 1; } compacted = f.bits as i64; }
        if f.number == 11 { event = true; }
    }
    if !matched { return 2; }
    if canceled || compacted > 0 { w.compacted = compacted; return 3; }
    if created == w.created || (created && event) { return 8; }
    let rc = watch_key(w.key, 1, message, cursor, value);
    if rc == 0 { w.created = true; }
    return rc;
}
fn next_watch(w: Watch&, ms: i64, pending: u8[>..]&, cursor: Cursor&, value: u8[>..]&) -> i64 {
    let until = h2::deadline(ms); if w.fd <= 0 || until == 0 { return 1; }
    for i in 1024 {
        if pending.len >= 5 {
            if pending[0] != 0 { return 8; }
            var length = 0; for j in 4 { length = length * 256 + pending[1 + j]; }
            if length > 4194304 { return 8; }
            if pending.len >= 5 + length {
                let rc = consume_watch(w, pending[5..5 + length], cursor, value);
                if rc != 0 { return rc; }
                let tail = str(pending[5 + length..]); pending.clear(); pending.append(tail); return 0;
            }
        }
        let rc = read_frame(w, until, pending); if rc != 0 { return rc; }
    }
    return 8;
}
// Recover at the Range header revision, including when the key is absent.
fn refresh(fd: i64, key: const u8[:], ms: i64, cursor: Cursor&, value: u8[>..]&) -> i64 {
    var rows: Entry[>..] = []; var raw = str(""); var revision = cursor.revision;
    let rc = scan(fd, key, "", ms, rows, raw, revision); if rc != 0 { return rc; }
    value.clear(); if rows.len == 1 { value.append(raw[rows[0].value..rows[0].value_end]); }
    cursor = Cursor { revision, rows.len == 1 }; return 0;
}

// Kine and etcd share the single-key MOD comparison with a Range failure branch.
fn encode_compare(key: const u8[:], expected: i64, value: const u8[:], remove: bool, dst: u8[>..]&) -> i64 {
    if key.len == 0 || key.len > 4096 || expected < 0 || value.len > 16370 || (remove && (expected == 0 || value.len != 0)) { return 1; }
    var compare = str("\x10\x02"); blob(compare, 26, key); compare.push(48); codec_protobuf::put(compare, expected as u64);
    var msg = str(""); blob(msg, 10, compare);
    var request = str(""); blob(request, 10, key);
    if remove {
        var deletion = str(""); blob(deletion, 26, request); blob(msg, 18, deletion);
    } else { write_op(msg, key, value); }
    var failure = str(""); blob(failure, 10, request); blob(msg, 26, failure);
    if msg.len > 16379 { return 1; }
    dst.clear(); dst.append(msg); return 0;
}
fn decode_compare(key: const u8[:], expected: i64, remove: bool, reply: const u8[:], revision: i64&) -> i64 {
    if key.len == 0 || key.len > 4096 || expected < 0 || (remove && expected == 0) || revision < 0 || reply.len > 65530 { return 1; }
    var fs: codec_protobuf::Field[>..] = []; if !fields(reply, fs) { return 1; }
    var rv = 0; var success = false; var kind = 0; var start = 0; var end = 0;
    for f in fs {
        if f.number == 1 {
            if f.wire != 2 { return 1; }
            rv = header_revision(reply[f.payload..f.stop]);
        } else if f.number == 2 {
            if f.wire != 0 || f.bits > 1 { return 1; }
            success = f.bits == 1;
        } else if f.number == 3 {
            var op: codec_protobuf::Field[>..] = [];
            if f.wire != 2 || !fields(reply[f.payload..f.stop], op) || op.len != 1 || op[0].wire != 2 { return 1; }
            kind = op[0].number; start = f.payload + op[0].payload; end = f.payload + op[0].stop;
        }
    }
    if rv <= 0 || kind == 0 { return 1; }
    if rv < revision { return 5; }
    let body = reply[start..end];
    if !success {
        if kind != 1 { return 1; }
        var rows: Entry[>..] = []; var observed = 0;
        if decode_range(key, "", body, rows, observed) != 0 || observed != rv || rows.len > 1 { return 1; }
        if (if rows.len == 0 { 0 } else { rows[0].modified }) == expected { return 1; }
        return 7;
    }
    if kind != (if remove { 3 } else { 2 }) || rv <= expected { return 1; }
    var result: codec_protobuf::Field[>..] = []; if !fields(body, result) { return 1; }
    var inner = 0; var deleted = false;
    for part in result {
        if part.number == 1 && part.wire == 2 { inner = header_revision(body[part.payload..part.stop]); }
        else if remove && part.number == 2 && part.wire == 0 && part.bits == 1 { deleted = true; }
        else { return 1; }
    }
    if inner != rv || deleted != remove { return 1; }
    revision = rv; return 0;
}
fn compare_key(fd: i64, key: const u8[:], expected: i64, value: const u8[:], remove: bool, ms: i64, revision: i64&) -> i64 {
    if revision < 0 { return 1; }
    var request = str(""); let rc = encode_compare(key, expected, value, remove, request); if rc != 0 { return rc; }
    var reply = str(""); let status = rpc(fd, "Txn", request, ms, reply); if status != 0 { return status; }
    return decode_compare(key, expected, remove, reply, revision);
}

// The member and cluster IDs are unsigned on the wire. Never narrow them to revisions.
struct Identity { cluster: u64 = 0, member: u64 = 0, term: u64 = 0, revision: i64 = 0 }
struct Status { node: Identity = Identity { .. }, leader: u64 = 0, committed: u64 = 0, applied: u64 = 0, learner: bool = false }
struct Endpoint { host: u8[..255] = "", port: i32 = 0 }
struct ReadPoint { cluster: u64 = 0, member: u64 = 0, term: u64 = 0, revision: i64 = 0, modified: i64 = 0, index: i64 = 0 }
fn parse_identity(raw: const u8[:], out: Identity&) -> bool {
    var attrs: codec_protobuf::Field[>..] = [];
    if !fields(raw, attrs) { return false; }
    var id = Identity { .. };
    for f in attrs {
        if f.number <= 4 && f.wire != 0 { return false; }
        if f.number == 1 { id.cluster = f.bits; }
        if f.number == 2 { id.member = f.bits; }
        if f.number == 3 {
            if f.bits > 9223372036854775807 { return false; }
            id.revision = f.bits as i64;
        }
        if f.number == 4 { id.term = f.bits; }
    }
    if id.cluster == 0 || id.member == 0 || id.term == 0 { return false; }
    out = id; return true;
}
fn decode_status(raw: const u8[:], out: Status&) -> i64 {
    if raw.len > 65530 { return 1; }
    var attrs: codec_protobuf::Field[>..] = [];
    if !fields(raw, attrs) { return 1; }
    var result = Status { .. }; var term: u64 = 0;
    for f in attrs {
        if f.number == 1 {
            if f.wire != 2 || !parse_identity(raw[f.payload..f.stop], result.node) { return 1; }
        } else if f.number >= 4 && f.number <= 7 {
            if f.wire != 0 { return 1; }
            if f.number == 4 { result.leader = f.bits; }
            if f.number == 5 { result.committed = f.bits; }
            if f.number == 6 { term = f.bits; }
            if f.number == 7 { result.applied = f.bits; }
        } else if f.number == 8 { return 6; }
        else if f.number == 10 {
            if f.wire != 0 || f.bits > 1 { return 1; } result.learner = f.bits == 1;
        }
    }
    if result.leader == 0 || term == 0 || result.node.term != term || result.applied == 0 || result.applied > result.committed { return 1; }
    if result.learner && result.node.member == result.leader { return 1; }
    out = result; return 0;
}
fn member_status(fd: i64, ms: i64, out: Status&) -> i64 {
    if fd <= 0 || ms < 1 || ms > 60000 { return 1; }
    var raw = str(""); var status = -1;
    if etcd_rpc::unary(fd, "/etcdserverpb.Maintenance/Status", "", 65530, ms, raw, status) != 0 || status != 0 { return 6; }
    return decode_status(raw, out);
}
// A normal Range request uses linearizable reads. Check identity on the Range
// response itself, without relying on a previous connection to the same address.
fn accept_read(key: const u8[:], raw: const u8[:], index: i64, point: ReadPoint&, value: u8[>..]&) -> i64 {
    if point.cluster == 0 || point.revision < 0 || index < 0 || raw.len > 65530 { return 1; }
    var attrs: codec_protobuf::Field[>..] = []; var id = Identity { .. };
    if !fields(raw, attrs) { return 1; }
    for f in attrs {
        if f.number == 1 && (f.wire != 2 || !parse_identity(raw[f.payload..f.stop], id)) { return 1; }
    }
    if id.cluster != point.cluster { return 2; }
    if id.term < point.term || id.revision < point.revision { return 5; }
    var rows: Entry[>..] = []; var rv = point.revision;
    let code = decode_range(key, "", raw, rows, rv); if code != 0 { return code; }
    var modified = 0; var saved = str("");
    if rows.len == 1 {
        modified = rows[0].modified; saved.append(raw[rows[0].value..rows[0].value_end]);
    }
    point = ReadPoint { id.cluster, id.member, id.term, rv, modified, index };
    value.clear(); value.append(saved); return 0;
}
fn read_cluster(nodes: const Endpoint[:], key: const u8[:], ms: i64, point: ReadPoint&, value: u8[>..]&) -> i64 {
    if point.cluster == 0 || point.revision < 0 || key.len == 0 || key.len > 4096 || nodes.len < 1 || nodes.len > 32 || ms < 1 || ms > 60000 { return 1; }
    for node in nodes { if node.host.len == 0 || contains(node.host, 0) || node.port <= 0 || node.port > 65535 { return 1; } }
    var input = str(""); blob(input, 10, key);
    var last = 6;
    for i in nodes.len {
        let fd = net::connect_tcp(nodes[i].host, nodes[i].port, ms as i32);
        if fd <= 0 { continue; }
        var reply = str(""); let rc = rpc(fd, "Range", input, ms, reply); net::close(fd);
        if rc != 0 { continue; }
        last = accept_read(key, reply, i, point, value);
        if last == 0 { return 0; }
    }
    return last;
}

// etcd Cluster v3. URLs are advertised metadata, never followed automatically.
struct Member {
    id:      u64          = 0, name: u8[..255] = "", learner: bool = false,
    peers:   u8[..512][4] = [default<u8[..512]>(); 4], peer_count: i64 = 0,
    clients: u8[..512][4] = [default<u8[..512]>(); 4], client_count: i64 = 0,
}
root struct Membership { source: Identity = Identity { .. }, members: Member[>..] = [], added: u64 = 0 }
fn member_index(view: const Membership&, id: u64) -> i64 {
    for i in view.members.len { if view.members[i].id == id { return i; } }
    return -1;
}
fn member_url(url: const u8[:]) -> bool {
    if url.len > 512 { return false; }
    let prefix = if starts_with(url, "http://") { 7 } else if starts_with(url, "https://") { 8 } else { 0 };
    if prefix == 0 || url.len <= prefix + 2 { return false; }
    var split = -1;
    for i in prefix..url.len {
        let c = url[i];
        if c <= 32 || c >= 127 || c == 47 || c == 64 || c == 63 || c == 35 { return false; }
        if c == 58 { split = i; }
    }
    if split <= prefix || split == url.len - 1 { return false; }
    let host = url[prefix..split];
    if host[0] == 91 {
        if host.len < 4 || host[host.len - 1] != 93 || !contains(host, 58) { return false; }
    } else if contains(host, 58) || contains(host, 91) || contains(host, 93) { return false; }
    var port = 0;
    for c in url[split + 1..] {
        if c < 48 || c > 57 { return false; }
        port = port * 10 + (c - 48); if port > 65535 { return false; }
    }
    return port > 0;
}
fn decode_member(raw: const u8[:], result: Member&) -> bool {
    var fs: codec_protobuf::Field[>..] = []; var pos = 0;
    if codec_protobuf::parse_message(raw, 0, fs, pos) != 0 { return false; }
    var m = Member { .. }; var named = false; var role = false;
    for f in fs {
        if f.number == 1 {
            if m.id != 0 || f.wire != 0 || f.bits == 0 { return false; } m.id = f.bits;
        } else if f.number == 2 {
            if named || f.wire != 2 || f.stop - f.payload > 255 || contains(raw[f.payload..f.stop], 0) { return false; }
            named = true; m.name = raw[f.payload..f.stop];
        } else if f.number == 3 || f.number == 4 {
            let url = raw[f.payload..f.stop]; if f.wire != 2 || !member_url(url) { return false; }
            if f.number == 3 {
                if m.peer_count >= 4 { return false; }
                for i in m.peer_count { if m.peers[i][..] == url { return false; } }
                m.peers[m.peer_count] = url; m.peer_count += 1;
            } else {
                if m.client_count >= 4 { return false; }
                for i in m.client_count { if m.clients[i][..] == url { return false; } }
                m.clients[m.client_count] = url; m.client_count += 1;
            }
        } else if f.number == 5 {
            if role || f.wire != 0 || f.bits > 1 { return false; }
            role = true; m.learner = f.bits == 1;
        }
    }
    if m.id == 0 || m.peer_count == 0 { return false; }
    result = m; return true;
}
fn member_request(method: const u8[:], id: u64, peer: const u8[:], view: const Membership&, out: u8[>..]&) -> bool {
    var msg = str("");
    if method == "MemberList" {
        if id != 0 || peer.len != 0 { return false; } msg.append("\x08\x01");
    } else {
        if view.source.cluster == 0 || view.members.len < 1 || view.members.len > 32 { return false; }
        for m in view.members {
            if m.id == 0 || m.peer_count < 1 || m.peer_count > 4 || m.client_count < 0 || m.client_count > 4 { return false; }
        }
        let index = member_index(view, id);
        if method == "MemberAdd" || method == "MemberUpdate" {
            if !member_url(peer) { return false; }
            for m in view.members {
                if m.id != id { for i in m.peer_count { if m.peers[i][..] == peer { return false; } } }
            }
        } else if peer.len > 0 { return false; }
        if method == "MemberAdd" {
            if id != 0 || view.members.len == 32 { return false; }
            blob(msg, 10, peer); msg.append("\x10\x01");
        } else {
            if id == 0 || index < 0 { return false; }
            msg.push(8); codec_protobuf::put(msg, id);
            if method == "MemberPromote" {
                if !view.members[index].learner || view.members[index].name.len == 0 { return false; }
            } else if method == "MemberRemove" {
                var remaining = 0;
                for m in view.members { if !m.learner && m.id != id { remaining += 1; } }
                if remaining == 0 { return false; }
            } else if method == "MemberUpdate" { blob(msg, 18, peer); }
            else { return false; }
        }
    }
    out.clear(); out.append(msg); return true;
}
fn accept_members(method: const u8[:], id: u64, peer: const u8[:], raw: const u8[:], view: Membership&) -> i64 {
    var request = str(""); if raw.len > 65530 || !member_request(method, id, peer, view, request) { return 1; }
    var fs: codec_protobuf::Field[>..] = []; var pos = 0;
    if codec_protobuf::parse_message(raw, 0, fs, pos) != 0 { return 1; }
    var source = Identity { .. }; var added = Member { .. }; var pending: Member[>..] = []; var voters = 0;
    let add = method == "MemberAdd";
    for f in fs {
        if f.number == 1 {
            if source.cluster != 0 || f.wire != 2 || !parse_identity(raw[f.payload..f.stop], source) { return 1; }
        } else if add && f.number == 2 {
            if added.id != 0 || f.wire != 2 || !decode_member(raw[f.payload..f.stop], added) { return 1; }
        } else if f.number == (if add { 3 } else { 2 }) {
            var item = Member { .. };
            if pending.len == 32 || f.wire != 2 || !decode_member(raw[f.payload..f.stop], item) { return 1; }
            for m in pending {
                if m.id == item.id { return 1; }
                for i in m.peer_count { for j in item.peer_count { if m.peers[i][..] == item.peers[j][..] { return 1; } } }
            }
            if !item.learner { voters += 1; } pending.push(item);
        }
    }
    if voters == 0 || source.cluster == 0 { return 1; }
    if view.source.cluster != 0 && source.cluster != view.source.cluster { return 2; }
    if source.term < view.source.term { return 5; }
    var present = false;
    for m in pending { if m.id == source.member { present = true; } }
    if !present && !(method == "MemberRemove" && source.member == id) { return 1; }
    if method != "MemberList" {
        if add && (added.id == 0 || !added.learner || added.peer_count != 1 || added.peers[0][..] != peer || member_index(view, added.id) >= 0) { return 1; }
        let delta = if add { 1 } else if method == "MemberRemove" { -1 } else { 0 };
        if pending.len != view.members.len + delta { return 1; }
        for m in pending {
            if add && m.id == added.id {
                if !m.learner || m.peer_count != 1 || m.peers[0][..] != peer { return 1; }
                continue;
            }
            let old = member_index(view, m.id); if old < 0 || (method == "MemberRemove" && m.id == id) { return 1; }
            if m.learner != (view.members[old].learner && !(method == "MemberPromote" && m.id == id)) { return 1; }
            if method == "MemberUpdate" && m.id == id {
                if m.peer_count != 1 || m.peers[0][..] != peer { return 1; }
            } else {
                if m.peer_count != view.members[old].peer_count { return 1; }
                for j in m.peer_count { if m.peers[j][..] != view.members[old].peers[j][..] { return 1; } }
            }
        }
    }
    view.source = source; view.added = added.id; view.members.clear(); view.members.append(pending); return 0;
}
fn membership_rpc(fd: i64, method: const u8[:], id: u64, peer: const u8[:], ms: i64, view: Membership&) -> i64 {
    var msg = str(""); if fd <= 0 || ms < 1 || ms > 60000 || !member_request(method, id, peer, view, msg) { return 1; }
    var reply = str(""); var status = -1;
    if etcd_rpc::unary(fd, str("/etcdserverpb.Cluster/", method), msg, 65530, ms, reply, status) != 0 || status != 0 { return 6; }
    return accept_members(method, id, peer, reply, view);
}
fn move_leader(fd: i64, current: const Status&, target: u64, ms: i64, view: const Membership&) -> i64 {
    let index = member_index(view, target);
    if fd <= 0 || ms < 1 || ms > 60000 || index < 0 || view.members[index].learner || view.members[index].name.len == 0 { return 1; }
    if current.node.cluster == 0 || current.node.cluster != view.source.cluster || current.node.term < view.source.term || current.learner || current.leader == target || current.node.member != current.leader || member_index(view, current.leader) < 0 { return 1; }
    var request = str("\x08"); codec_protobuf::put(request, target);
    var reply = str(""); var status = -1;
    if etcd_rpc::unary(fd, "/etcdserverpb.Maintenance/MoveLeader", request, 65530, ms, reply, status) != 0 || status != 0 { return 6; }
    // A successful RPC still needs a fresh Status quorum before using the target.
    if reply.len == 0 { return 0; }
    var attrs: codec_protobuf::Field[>..] = []; var identity = Identity { .. };
    if !fields(reply, attrs) || attrs.len != 1 || attrs[0].number != 1 || attrs[0].wire != 2 || !parse_identity(reply[attrs[0].payload..attrs[0].stop], identity) { return 1; }
    return if identity.cluster == current.node.cluster { 0 } else { 2 };
}

// SnapshotResponse carries page data followed by one distinct SHA-256 message.
// A zero remaining_bytes on the last data chunk does not finish the RPC.
struct Snapshot {
    bytes: i64    = 0, chunks: i64 = 0, remaining: i64 = 0, version: u8[..64] = "",
    hash:  u8[32] = [0; 32], sealed: bool = false,
}
fn snapshot_chunk(msg: const u8[:], limit: i64, stage: u8[>..]&, state: Snapshot&) -> i64 {
    if limit < 4096 || limit > 67108864 || msg.len > 65530 || state.sealed || state.bytes != stage.len || state.chunks < 0 || state.chunks > 16384 { return 10; }
    var attrs: codec_protobuf::Field[>..] = [];
    if !fields(msg, attrs) { return 1; }
    var left = 0; var first = 0; var last = 0; var version: u8[..64] = "";
    for f in attrs {
        if f.number == 1 && f.wire != 2 { return 1; }
        if f.number == 2 {
            if f.wire != 0 || f.bits > 67108864 { return 1; }
            left = f.bits as i64;
        }
        if f.number == 3 {
            if f.wire != 2 { return 1; }
            first = f.payload; last = f.stop;
        }
        if f.number == 4 {
            if f.wire != 2 || f.stop - f.payload > 64 { return 1; }
            for c in msg[f.payload..f.stop] { if c < 33 || c > 126 { return 1; } }
            version = msg[f.payload..f.stop];
        }
    }
    let data = msg[first..last];
    if state.chunks > 0 && state.version[..] != version[..] { return 10; }
    if state.bytes > 0 && state.remaining == 0 {
        if left != 0 || data.len != 32 || state.bytes > limit || state.bytes % 4096 != 0 { return 10; }
        let checksum = etcd_sha::sha256(stage);
        if checksum[..] != data { return 11; }
        state.hash = checksum; state.sealed = true; return 0;
    }
    if data.len < 1 || data.len > 32768 || stage.len + data.len + left > limit || state.chunks >= 16384 { return 10; }
    if state.bytes == 0 {
        if state.chunks != 0 || state.remaining != 0 || (data.len + left) % 4096 != 0 { return 10; }
    } else if state.remaining != data.len + left { return 10; }
    stage.append(data);
    state.bytes = stage.len; state.chunks += 1; state.remaining = left; state.version = version;
    return 0;
}
fn snapshot_stream(fd: i64, ms: i64, limit: i64, out: u8[>..]&, receipt: Snapshot&) -> i64 {
    let until = h2::deadline(ms);
    if fd <= 0 || until == 0 || limit < 4096 || limit > 67108864 || out.len != 0 { return 1; }
    var call = etcd_rpc::Call { .. };
    if etcd_rpc::start_h2(call, fd, "/etcdserverpb.Maintenance/Snapshot", "", 65530, until) != 0 { return 6; }
    var io = h2::Transport { .. };
    return receive_snapshot(io, fd, until, limit, out, receipt);
}
fn receive_snapshot(io: h2::Transport&, fd: i64, until: i64, limit: i64, out: u8[>..]&, receipt: Snapshot&) -> i64 {
    var channel = Watch { fd: fd, .. };
    var pending = str(""); var stage = str(""); var state = Snapshot { .. };
    for frame in 65536 {
        let code = stream_frame(io, channel, until, pending, true);
        if code == 9 {
            if !state.sealed || pending.len != 0 { return 10; }
            stage.append(state.hash);
            out.append(stage); receipt = state; return 0;
        }
        if code != 0 { return code; }
        var pos = 0;
        while pending.len - pos >= 5 {
            if state.sealed || pending[pos] != 0 { return 8; }
            var size = 0;
            for j in 4 { size = size * 256 + pending[pos + 1 + j]; }
            if size > 65530 { return 10; }
            if pending.len - pos < 5 + size { break; }
            let rc = snapshot_chunk(pending[pos + 5..pos + 5 + size], limit, stage, state);
            if rc != 0 { return rc; }
            pos += 5 + size;
        }
        if pos > 0 { let tail = str(pending[pos..]); pending.clear(); pending.append(tail); }
    }
    return 10;
}
fn save_snapshot(fd: i64, ms: i64, limit: i64, path: const u8[:], receipt: Snapshot&) -> i64 {
    if path.len == 0 || contains(path, 0) { return 1; }
    var image = str(""); var tmp = Snapshot { .. };
    let rc = snapshot_stream(fd, ms, limit, image, tmp);
    if rc != 0 { return rc; }
    if !write_file_atomic(path, image) { return 12; }
    receipt = tmp;
    return 0;
}

// The TTL query may report zero during its final second. Absence is -1.
// A one-request KeepAlive stream instead reports absence with TTL zero.
struct Lease { source: Identity = Identity { .. }, id: i64 = 0, ttl: i64 = 0, granted: i64 = 0, exists: bool = false }
struct LeaseKey { start: i64, stop: i64 }
fn lease_request(method: const u8[:], id: i64, ttl: i64, keys: bool, out: u8[>..]&) -> bool {
    if id < 0 { return false; }
    var buf = str("\x08");
    if method == "LeaseGrant" {
        if ttl < 1 || ttl > 9000000000 || keys { return false; }
        codec_protobuf::put(buf, ttl as u64);
        if id != 0 { buf.push(16); codec_protobuf::put(buf, id as u64); }
    } else {
        if id == 0 || ttl != 0 || (method != "LeaseTimeToLive" && method != "LeaseKeepAlive" && method != "LeaseRevoke") { return false; }
        codec_protobuf::put(buf, id as u64);
        if keys { if method != "LeaseTimeToLive" { return false; } buf.append("\x10\x01"); }
    }
    out.clear(); out.append(buf); return true;
}
fn decode_lease(method: const u8[:], id: i64, keys: bool, raw: const u8[:], state: Lease&, rows: LeaseKey[>..]&) -> i64 {
    let grant = method == "LeaseGrant"; let query = method == "LeaseTimeToLive"; let revoke = method == "LeaseRevoke";
    if (!grant && !query && !revoke && method != "LeaseKeepAlive") || (keys && !query) || id < 0 || (!grant && id == 0) || raw.len > 65530 { return 1; }
    var parts: codec_protobuf::Field[>..] = []; var pos = 0;
    if codec_protobuf::parse_message(raw, 0, parts, pos) != 0 { return 1; }
    var seen = 0; var next = Lease { .. }; var pending: LeaseKey[>..] = [];
    for f in parts {
        if f.number > 5 || f.depth != 0 { return 1; }
        let mask = 1 << f.number;
        if f.number != 5 && (seen & mask) != 0 { return 1; } seen |= mask;
        if f.number == 1 {
            if f.wire != 2 || !parse_identity(raw[f.payload..f.stop], next.source) { return 1; }
        } else if revoke { return 1; }
        else if f.number == 5 {
            if !keys || f.wire != 2 || f.stop <= f.payload || f.stop - f.payload > 4096 || pending.len >= 256 { return 1; }
            for r in pending { if raw[r.start..r.stop] == raw[f.payload..f.stop] { return 1; } }
            pending.push(LeaseKey { f.payload, f.stop });
        } else if f.number == 4 && grant {
            if f.wire != 2 || f.payload != f.stop { return 1; }
        } else {
            if f.wire != 0 { return 1; }
            if f.number == 2 {
                if f.bits == 0 || f.bits > 9223372036854775807 { return 1; }
                next.id = f.bits as i64;
            } else if f.number == 3 {
                if query && f.bits == 0xffffffffffffffff { next.ttl = -1; }
                else if f.bits <= 9223372036854775807 { next.ttl = f.bits as i64; }
                else { return 1; }
            } else if f.number == 4 && query && f.bits <= 9000000000 { next.granted = f.bits as i64; }
            else { return 1; }
        }
    }
    if next.source.cluster == 0 { return 1; }
    if revoke { next.id = id; }
    if next.id == 0 || (id != 0 && next.id != id) { return 1; }
    if query {
        next.exists = next.ttl >= 0;
        if next.exists && next.granted < 1 { return 1; }
        if !next.exists && (next.granted != 0 || pending.len != 0) { return 1; }
    } else if !revoke {
        if (grant && next.ttl == 0) || next.ttl > 9000000000 { return 1; }
        next.exists = next.ttl > 0; next.granted = next.ttl;
    }
    if state.source.cluster != 0 && state.source.cluster != next.source.cluster { return 2; }
    rows.clear(); rows.append(pending); state = next; return 0;
}
fn lease_call(fd: i64, method: const u8[:], id: i64, ttl: i64, keys: bool, ms: i64, state: Lease&, rows: LeaseKey[>..]&, raw: u8[>..]&) -> i64 {
    if fd <= 0 || ms < 1 || ms > 60000 { return 1; }
    var msg = str(""); if !lease_request(method, id, ttl, keys, msg) { return 1; }
    var reply = str(""); var status = -1;
    if etcd_rpc::unary(fd, str("/etcdserverpb.Lease/", method), msg, 65530, ms, reply, status) != 0 || status != 0 { return 6; }
    let rc = decode_lease(method, id, keys, reply, state, rows); if rc != 0 { return rc; }
    raw.clear(); raw.append(reply); return 0;
}
fn lease_grant(fd: i64, id: i64, ttl: i64, ms: i64, state: Lease&) -> i64 {
    var rows: LeaseKey[>..] = []; var raw = str("");
    return lease_call(fd, "LeaseGrant", id, ttl, false, ms, state, rows, raw);
}
fn lease_ttl(fd: i64, id: i64, ms: i64, state: Lease&, rows: LeaseKey[>..]&, raw: u8[>..]&) -> i64 {
    return lease_call(fd, "LeaseTimeToLive", id, 0, true, ms, state, rows, raw);
}
fn lease_keep_alive(fd: i64, id: i64, ms: i64, state: Lease&) -> i64 {
    var rows: LeaseKey[>..] = []; var raw = str("");
    return lease_call(fd, "LeaseKeepAlive", id, 0, false, ms, state, rows, raw);
}
fn lease_revoke(fd: i64, id: i64, ms: i64, state: Lease&) -> i64 {
    var rows: LeaseKey[>..] = []; var raw = str("");
    return lease_call(fd, "LeaseRevoke", id, 0, false, ms, state, rows, raw);
}
fn put_leased(fd: i64, key: const u8[:], value: const u8[:], id: i64, ms: i64, revision: i64&) -> i64 {
    if key.len == 0 || key.len > 4096 || value.len > 16370 || id < 1 { return 1; }
    var msg = str(""); blob(msg, 10, key); blob(msg, 18, value); msg.push(24); codec_protobuf::put(msg, id as u64);
    return mutation(fd, "Put", msg, ms, revision);
}

// Times are monotonic milliseconds. A renewal starts unconfirmed and due now.
struct Renewal {
    id:     i64 = 0, ttl: i64 = 0, due: i64 = 0, expires: i64 = 0, count: i64 = 0,
    member: u64 = 0, term: u64 = 0,
}
struct Keeper {
    cluster:     u64 = 0, channel: Watch = Watch { .. }, index: i64 = 0,
    connections: i64 = 0, failures: i64 = 0,
}
fn close_keeper(k: Keeper&) {
    if k.channel.fd > 0 { net::close(k.channel.fd); }
    k.channel = Watch { .. };
}
fn select_renewal(items: const Renewal[:], now: i64) -> i64 {
    if now < 0 || items.len < 1 || items.len > 256 { return -1; }
    var pick = 0;
    for i in items.len {
        let item = items[i];
        if item.id <= 0 || item.count < 0 || item.due < 0 || item.expires < 0 { return -1; }
        for j in i { if items[j].id == item.id { return -1; } }
        if item.count == 0 {
            if item.due != 0 || item.expires != 0 || item.ttl != 0 { return -1; }
        } else {
            if item.due >= item.expires || item.ttl <= 0 || item.ttl > 9000000000 { return -1; }
            if now >= item.expires { return -13; }
        }
        if item.due < items[pick].due { pick = i; }
    }
    return pick;
}
fn confirm_renewal(cluster: u64, sent: i64, received: i64, reply: const Lease&, item: Renewal&) -> i64 {
    if cluster == 0 || item.id <= 0 || item.count < 0 || item.count == 9223372036854775807 || sent < 0 || received < sent || sent < item.due { return 1; }
    if reply.id != item.id || reply.source.cluster != cluster || reply.source.member == 0 || reply.source.term == 0 { return 2; }
    if reply.source.term < item.term { return 5; }
    if !reply.exists || reply.ttl <= 0 { return 13; }
    if reply.ttl > 9000000000 || sent > 9223372036854775807 - reply.ttl * 1000 { return 1; }
    let duration = reply.ttl * 1000;
    if received >= sent + duration || (item.count != 0 && received >= item.expires) { return 13; }
    item = Renewal { item.id, reply.ttl, sent + duration / 3, sent + duration, item.count + 1, reply.source.member, reply.source.term };
    return 0;
}
// A single outstanding request prevents ambiguous response attribution.
fn pulse(w: Watch&, id: i64, cluster: u64, ms: i64, reply: Lease&) -> i64 {
    var io = h2::Transport { .. };
    return pulse_stream(io, "", w, id, cluster, ms, reply);
}
fn pulse_stream(io: h2::Transport&, authority: const u8[:], w: Watch&, id: i64, cluster: u64, ms: i64, reply: Lease&) -> i64 {
    let until = h2::deadline(ms);
    if w.fd <= 0 || until == 0 || id <= 0 || cluster == 0 { return 1; }
    var msg = str(""); var packet = str(""); var wire = str(""); var pending = str("");
    if !lease_request("LeaseKeepAlive", id, 0, false, msg) || etcd_rpc::encode(msg, 64, packet) != 0 { return 1; }
    if !w.account {
        if w.headers || w.settings || !h2::request_bytes("/etcdserverpb.Lease/LeaseKeepAlive", packet, wire, false, authority) { return 1; }
        w.account = true;
    } else {
        for j in 128 {
            if w.connection >= packet.len && w.window >= packet.len { break; }
            let rc = stream_frame(io, w, until, pending, false); if rc != 0 { return rc; }
            if pending.len != 0 { return 8; }
        }
        if w.connection < packet.len || w.window < packet.len { return 8; }
        h2::frame(wire, 0, 0, 1, packet);
    }
    if !h2::transmit(io, w.fd, until, wire) { return 6; }
    w.window -= packet.len; w.connection -= packet.len;
    for j in 256 {
        let rc = stream_frame(io, w, until, pending, false); if rc != 0 { return rc; }
        if pending.len < 5 { continue; }
        if pending[0] != 0 { return 8; }
        var n = 0; for i in 1..5 { n = n * 256 + pending[i]; }
        if n > 4096 || pending.len > n + 5 { return 8; }
        if pending.len == n + 5 {
            var keys: LeaseKey[>..] = [];
            var parsed = Lease { source: Identity { cluster: cluster, .. }, .. };
            let result = decode_lease("LeaseKeepAlive", id, false, pending[5..], parsed, keys);
            if result != 0 { return result; }
            reply = parsed; return 0;
        }
    }
    return 8;
}
fn next_renewal(nodes: const Endpoint[:], ms: i64, k: Keeper&, items: Renewal[:]) -> i64 {
    if nodes.len < 1 || nodes.len > 32 || ms < 1 || ms > 60000 || k.cluster == 0 || k.index < 0 || k.index >= nodes.len { return 1; }
    for node in nodes { if node.host.len == 0 || contains(node.host, 0) || node.port <= 0 || node.port > 65535 { return 1; } }
    let index = select_renewal(items, clock_ns() / 1000000); if index < 0 { if index == -13 { close_keeper(k); } return -index; }
    var limit: i64 = 9223372036854775807;
    for item in items { if item.count > 0 { limit = min(limit, item.expires); } }
    loop {
        let now = clock_ns() / 1000000;
        if now >= limit { close_keeper(k); return 13; }
        let wait = min(items[index].due, limit) - now; if wait <= 0 { break; }
        sleep_ms(min(wait, 60000));
    }
    for attempt in 2 * nodes.len + 1 {
        var now = clock_ns() / 1000000; if now >= limit { close_keeper(k); return 13; }
        if k.channel.fd == 0 {
            let node = nodes[k.index];
            let fd = net::connect_tcp(node.host, node.port, min(ms, limit - now) as i32);
            if fd > 0 { k.channel = Watch { fd: fd, .. }; k.connections += 1; }
        }
        var rc = 6;
        if k.channel.fd > 0 {
            now = clock_ns() / 1000000; if now >= limit { close_keeper(k); return 13; }
            var reply = Lease { .. };
            rc = pulse(k.channel, items[index].id, k.cluster, min(ms, limit - now), reply);
            if rc == 0 {
                let ack = clock_ns() / 1000000;
                if ack >= limit { close_keeper(k); return 13; }
                rc = confirm_renewal(k.cluster, now, ack, reply, items[index]);
                if rc == 0 { return 0; }
            }
        }
        close_keeper(k); k.failures += 1;
        if rc != 6 && rc != 8 && rc != 5 { return rc; }
        k.index = (k.index + 1) % nodes.len;
    }
    return if clock_ns() / 1000000 >= limit { 13 } else { 6 };
}
fn renew_batch(nodes: const Endpoint[:], ms: i64, k: Keeper&, items: Renewal[:], steps: i64) -> i64 {
    if steps < 1 || steps > 1000000 { return 1; }
    for i in steps { let rc = next_renewal(nodes, ms, k, items); if rc != 0 { return rc; } }
    return 0;
}

struct Credentials {
    host:  const u8[:],
    port:  i32,
    trust: const u8[:],
    leaf:  const u8[:],
    key:   const u8[:],
    utc:   i64,
}
// One authenticated connection per RPC. The caller owns the connected socket.
fn secure_packet(host: const u8[:], port: i32, path: const u8[:], input: const u8[:], out: u8[>..]&, finish: bool = true) -> bool {
    if host.len == 0 || host.len > 253 || port < 1 || port > 65535 || !etcd_rpc::valid_path(path) { return false; }
    for c in host { if !((c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 45 || c == 46) { return false; } }
    var msg = str("");
    if etcd_rpc::encode(input, 16379, msg) != 0 { return false; }
    return h2::request_bytes(path, msg, out, finish, str(host, ":", port));
}
fn secure_start(io: h2::Transport&, fd: i64, auth: const Credentials&, path: const u8[:], input: const u8[:], until: i64, finish: bool = true) -> i64 {
    var wire = str("");
    if !io.secure || fd <= 0 || until == 0 || !secure_packet(auth.host, auth.port, path, input, wire, finish) { return 1; }
    if !h2::timed(fd, until) || !crypto_tls::mutual_h2(fd, auth.host, auth.trust, auth.utc, auth.leaf, auth.key, io.channel) { return 6; }
    if !h2::transmit(io, fd, until, wire) { return 6; }
    return 0;
}
fn secure_snapshot(fd: i64, auth: const Credentials&, ms: i64, limit: i64, out: u8[>..]&, receipt: Snapshot&) -> i64 {
    if limit < 4096 || limit > 67108864 || out.len != 0 { return 1; }
    let until = h2::deadline(ms);
    var io = h2::Transport { secure: true, .. }; defer crypto_tls::reset(io.channel);
    let rc = secure_start(io, fd, auth, "/etcdserverpb.Maintenance/Snapshot", "", until);
    if rc != 0 { return rc; }
    return receive_snapshot(io, fd, until, limit, out, receipt);
}
fn secure_rpc(fd: i64, auth: const Credentials&, path: const u8[:], input: const u8[:], ms: i64, reply: u8[>..]&) -> i64 {
    let until = h2::deadline(ms);
    var io = h2::Transport { secure: true, .. }; defer crypto_tls::reset(io.channel);
    let rc = secure_start(io, fd, auth, path, input, until);
    if rc != 0 { return rc; }
    var body = str(""); var code = -1;
    if h2::receive_stream(io, fd, until, false, path, 65530, body, code) != 0 || code != 0 { return 6; }
    if clock_ns() > until || etcd_rpc::decode(body, 65530, reply) != 0 { return 6; }
    return 0;
}
fn secure_status(fd: i64, auth: const Credentials&, ms: i64, out: Status&) -> i64 {
    var reply = str("");
    let rc = secure_rpc(fd, auth, "/etcdserverpb.Maintenance/Status", "", ms, reply);
    if rc != 0 { return rc; }
    return decode_status(reply, out);
}
fn secure_read(fd: i64, auth: const Credentials&, key: const u8[:], ms: i64, point: ReadPoint&, value: u8[>..]&) -> i64 {
    if key.len == 0 || key.len > 4096 || point.cluster == 0 || point.revision < 0 { return 1; }
    var input = str(""); blob(input, 10, key); var reply = str("");
    let rc = secure_rpc(fd, auth, "/etcdserverpb.KV/Range", input, ms, reply);
    if rc != 0 { return rc; }
    return accept_read(key, reply, 0, point, value);
}
fn accept_write(raw: const u8[:], prior: Identity&) -> i64 {
    var fields_out: codec_protobuf::Field[>..] = []; var id = Identity { .. };
    if !fields(raw, fields_out) || fields_out.len != 1 { return 1; }
    let f = fields_out[0];
    if f.number != 1 || f.wire != 2 || !parse_identity(raw[f.payload..f.stop], id) || id.revision < 1 { return 1; }
    if id.cluster != prior.cluster { return 2; }
    if id.term < prior.term || id.revision <= prior.revision { return 5; }
    prior = id; return 0;
}
fn secure_put(fd: i64, auth: const Credentials&, key: const u8[:], value: const u8[:], ms: i64, prior: Identity&, lease: i64 = 0) -> i64 {
    if lease < 0 || key.len == 0 || key.len > 4096 || value.len > 16370 || prior.cluster == 0 || prior.revision < 0 { return 1; }
    var input = str(""); blob(input, 10, key); blob(input, 18, value); var reply = str("");
    if lease != 0 { input.push(24); codec_protobuf::put(input, lease as u64); }
    let rc = secure_rpc(fd, auth, "/etcdserverpb.KV/Put", input, ms, reply);
    if rc != 0 { return rc; }
    return accept_write(reply, prior);
}

fn reply_source(raw: const u8[:], id: Identity&) -> bool {
    var fs: codec_protobuf::Field[>..] = [];
    if !fields(raw, fs) { return false; }
    for f in fs {
        if f.number == 1 { return f.wire == 2 && parse_identity(raw[f.payload..f.stop], id); }
    }
    return false;
}
fn accept_compare(key: const u8[:], expected: i64, remove: bool, raw: const u8[:], prior: Identity&) -> i64 {
    var id = Identity { .. };
    if prior.cluster == 0 || !reply_source(raw, id) { return 1; }
    if id.cluster != prior.cluster { return 2; }
    if id.term < prior.term { return 5; }
    var rev = prior.revision;
    let rc = decode_compare(key, expected, remove, raw, rev);
    if rc != 0 { return rc; }
    if rev <= prior.revision { return 5; }
    prior = id; return 0;
}
fn secure_compare(fd: i64, auth: const Credentials&, key: const u8[:], expected: i64, value: const u8[:], remove: bool, ms: i64, prior: Identity&) -> i64 {
    var input = str(""); var raw = str("");
    if prior.cluster == 0 || prior.revision < 0 || encode_compare(key, expected, value, remove, input) != 0 { return 1; }
    let rc = secure_rpc(fd, auth, "/etcdserverpb.KV/Txn", input, ms, raw);
    if rc != 0 { return rc; }
    return accept_compare(key, expected, remove, raw, prior);
}
fn secure_lease(fd: i64, auth: const Credentials&, method: const u8[:], id: i64, ttl: i64, keys: bool, ms: i64, state: Lease&, rows: LeaseKey[>..]&, raw: u8[>..]&) -> i64 {
    var input = str(""); var reply = str("");
    if state.source.cluster == 0 || !lease_request(method, id, ttl, keys, input) { return 1; }
    let rc = secure_rpc(fd, auth, str("/etcdserverpb.Lease/", method), input, ms, reply);
    if rc != 0 { return rc; }
    let result = decode_lease(method, id, keys, reply, state, rows);
    if result != 0 { return result; }
    raw.clear(); raw.append(reply); return 0;
}

root struct SecureStream {
    prefix:    bool          = false,
    authority: u8[..260]     = "",
    batch:     u8[>..]       = [], changes: Change[>..] = [], pos: i64 = 0,
    w:         Watch         = Watch { .. },
    cluster:   u64           = 0,
    floor:     i64           = 0,
    io:        h2::Transport = h2::Transport { secure: true, .. },
    pending:   u8[>..]       = [],
}
fn reset_stream(s: SecureStream&) {
    crypto_tls::reset(s.io.channel); s.io.pos = 0; s.io.pending.clear();
    s.prefix = false; s.authority = ""; s.pos = 0; s.batch.clear(); s.changes.clear(); s.pending.clear(); s.w = Watch { .. }; s.cluster = 0; s.floor = 0;
}
fn secure_watch(fd: i64, auth: const Credentials&, key: const u8[:], from: i64, cluster: u64, ms: i64, s: SecureStream&) -> i64 {
    if s.w.fd != 0 || cluster == 0 || key.len == 0 || key.len > 4096 || from < 1 { return 1; }
    var create = str(""); blob(create, 10, key); create.push(24); codec_protobuf::put(create, from as u64);
    create.append("\x38\x01"); var input = str(""); blob(input, 10, create);
    let rc = secure_start(s.io, fd, auth, "/etcdserverpb.Watch/Watch", input, h2::deadline(ms), false);
    if rc != 0 { reset_stream(s); return rc; }
    s.w = Watch { fd, key, .. }; s.cluster = cluster; s.floor = from; return 0;
}
// Validate the entire response before exposing even the first event.
fn stage_events(w: Watch&, cluster: u64, floor: i64, msg: const u8[:], previous: i64, changes: Change[>..]&) -> i64 {
    if floor < 1 || cluster == 0 || previous < 0 || changes.len != 0 || msg.len > 4194304 { return 1; }
    var id = Identity { .. }; var parts: codec_protobuf::Field[>..] = [];
    if !fields(msg, parts) { return 1; }
    var created = false; var canceled = false; var compacted = 0; var matched = false;
    var staged: Change[>..] = []; var last = previous;
    for f in parts {
        if f.number == 1 && (f.wire != 2 || !parse_identity(msg[f.payload..f.stop], id)) { return 1; }
        if f.number == 2 { matched = f.wire == 0 && f.bits == 1; }
        if f.number == 3 || f.number == 4 || f.number == 7 {
            if f.wire != 0 || f.bits > 1 { return 1; }
            if f.number == 3 { created = f.bits == 1; }
            if f.number == 4 { canceled = f.bits == 1; }
            if f.number == 7 && f.bits != 0 { return 4; }
        }
        if f.number == 5 { if f.wire != 0 || f.bits > 9223372036854775807 { return 1; } compacted = f.bits as i64; }
        if f.number == 11 {
            var change = Change { .. }; let rc = decode_change(w.key, msg, f, change);
            if rc != 0 { return rc; }
            if change.revision < floor || change.revision <= last { return 5; }
            last = change.revision; staged.push(change);
        }
    }
    if !matched || id.cluster != cluster { return 2; }
    if canceled || compacted != 0 { w.compacted = compacted; return 3; }
    if created == w.created || (created && staged.len != 0) { return 8; }
    if staged.len != 0 && last > id.revision { return 5; }
    changes.append(staged); w.created = true; return 0;
}
fn deliver_event(s: SecureStream&, cursor: Cursor&, value: u8[>..]&) -> i64 {
    if s.pos < 0 || s.pos >= s.changes.len { return 8; }
    let item = s.changes[s.pos];
    if item.revision <= cursor.revision || item.start < 0 || item.end < item.start || item.end > s.batch.len { return 5; }
    value.clear(); if item.present { value.append(s.batch[item.start..item.end]); }
    cursor = Cursor { item.revision, item.present }; s.pos += 1;
    if s.pos == s.changes.len { s.changes.clear(); s.pos = 0; s.batch.clear(); }
    return 0;
}
fn secure_next(s: SecureStream&, ms: i64, cursor: Cursor&, value: u8[>..]&) -> i64 {
    let until = h2::deadline(ms);
    if s.prefix || s.w.fd <= 0 || s.floor < 1 || until == 0 { return 1; }
    let rc = receive_event(s, until, cursor, value);
    if rc != 0 {
        let compacted = s.w.compacted; reset_stream(s); s.w.compacted = compacted;
    }
    return rc;
}
fn receive_event(s: SecureStream&, until: i64, cursor: Cursor&, value: u8[>..]&) -> i64 {
    if s.changes.len != 0 { return deliver_event(s, cursor, value); }
    for i in 1024 {
        if s.pending.len >= 5 {
            if s.pending[0] != 0 { return 8; }
            var n = 0; for j in 4 { n = n * 256 + s.pending[1 + j]; }
            if n > 4194304 { return 8; }
            if s.pending.len >= 5 + n {
                let rc = stage_events(s.w, s.cluster, s.floor, s.pending[5..5 + n], cursor.revision, s.changes);
                if rc != 0 { return rc; }
                if s.changes.len != 0 { s.batch.append(s.pending[5..5 + n]); }
                let tail = str(s.pending[5 + n..]); s.pending.clear(); s.pending.append(tail);
                if s.changes.len != 0 { return deliver_event(s, cursor, value); }
                return 0;
            }
        }
        let rc = stream_frame(s.io, s.w, until, s.pending, false);
        if rc != 0 { return rc; }
    }
    return 8;
}
fn secure_keep_open(fd: i64, auth: const Credentials&, cluster: u64, ms: i64, s: SecureStream&) -> i64 {
    if fd <= 0 || cluster == 0 || s.w.fd != 0 || auth.port < 1 || auth.port > 65535 { return 1; }
    if !h2::timed(fd, h2::deadline(ms)) || !crypto_tls::mutual_h2(fd, auth.host, auth.trust, auth.utc, auth.leaf, auth.key, s.io.channel) { return 6; }
    s.w = Watch { fd: fd, .. }; s.authority = str(auth.host, ":", auth.port); s.cluster = cluster; return 0;
}
fn secure_pulse(s: SecureStream&, id: i64, ms: i64, reply: Lease&) -> i64 {
    if s.floor != 0 || s.cluster == 0 { return 1; }
    let rc = pulse_stream(s.io, s.authority, s.w, id, s.cluster, ms, reply);
    if rc != 0 { reset_stream(s); }
    return rc;
}
fn secure_compact(fd: i64, auth: const Credentials&, through: i64, ms: i64, prior: Identity&) -> i64 {
    if prior.cluster == 0 || prior.revision < 0 || through < 1 || through > prior.revision { return 1; }
    var input = str("\x08"); codec_protobuf::put(input, through as u64); var raw = str("");
    let rc = secure_rpc(fd, auth, "/etcdserverpb.KV/Compact", input, ms, raw);
    if rc != 0 { return rc; }
    var id = Identity { .. };
    if !reply_source(raw, id) { return 1; }
    if id.cluster != prior.cluster { return 2; }
    if id.term < prior.term || id.revision < prior.revision { return 5; }
    prior = id; return 0;
}
fn secure_refresh(fd: i64, auth: const Credentials&, key: const u8[:], cluster: u64, ms: i64, cursor: Cursor&, value: u8[>..]&) -> i64 {
    var point = ReadPoint { cluster: cluster, revision: cursor.revision, .. };
    let rc = secure_read(fd, auth, key, ms, point, value);
    if rc != 0 { return rc; }
    cursor = Cursor { point.revision, point.modified != 0 }; return 0;
}

// A completed response may contain several revisions or several keys at one revision.
root struct PrefixBatch {
    source:    Identity    = Identity { .. },
    created:   bool        = false,
    fragments: i64         = 0,
    rows:      Change[>..] = [],
    raw:       u8[>..]     = [],
}
fn prefix_end(prefix: const u8[:], out: u8[>..]&) -> bool {
    if prefix.len == 0 || prefix.len > 4096 { return false; }
    var n = prefix.len;
    while n > 0 && prefix[n - 1] == 255 { n -= 1; }
    var end = str(prefix[..n]);
    if n == 0 { end.push(0); } else { end[n - 1] += 1; }
    out.clear(); out.append(end); return true;
}
fn secure_prefix(fd: i64, auth: const Credentials&, prefix: const u8[:], from: i64, cluster: u64, ms: i64, s: SecureStream&) -> i64 {
    var end = str("");
    if s.w.fd != 0 || cluster == 0 || from < 1 || !prefix_end(prefix, end) { return 1; }
    var create = str(""); blob(create, 10, prefix); blob(create, 18, end);
    create.push(24); codec_protobuf::put(create, from as u64); create.append("\x38\x01\x40\x01");
    var input = str(""); blob(input, 10, create);
    let rc = secure_start(s.io, fd, auth, "/etcdserverpb.Watch/Watch", input, h2::deadline(ms), false);
    if rc != 0 { reset_stream(s); return rc; }
    s.w = Watch { fd, prefix, .. }; s.cluster = cluster; s.floor = from; s.prefix = true; return 0;
}
// Private staging area, discarded on error. 14 means the response continues.
fn prefix_piece(s: SecureStream&, msg: const u8[:], previous: i64, stage: PrefixBatch&) -> i64 {
    if msg.len > 4194304 - stage.raw.len || stage.fragments >= 1024 { return 8; }
    var id = Identity { .. }; var fs: codec_protobuf::Field[>..] = [];
    if !fields(msg, fs) { return 1; }
    var created = false; var canceled = false; var compacted = 0; var matched = false; var more = false;
    let before = stage.rows.len;
    for f in fs {
        if f.number == 1 && (f.wire != 2 || !parse_identity(msg[f.payload..f.stop], id)) { return 1; }
        if f.number == 2 { matched = f.wire == 0 && f.bits == 1; }
        if f.number == 3 || f.number == 4 || f.number == 7 {
            if f.wire != 0 || f.bits > 1 { return 1; }
            if f.number == 3 { created = f.bits == 1; }
            if f.number == 4 { canceled = f.bits == 1; }
            if f.number == 7 { more = f.bits == 1; }
        }
        if f.number == 5 { if f.wire != 0 || f.bits > 9223372036854775807 { return 1; } compacted = f.bits as i64; }
        if f.number == 11 {
            if stage.rows.len >= 16384 { return 8; }
            var row = Change { .. }; let rc = decode_change(s.w.key, msg, f, row, true);
            if rc != 0 { return rc; }
            if row.revision <= previous || row.revision < s.floor { return 5; }
            if stage.rows.len > 0 && row.revision < stage.rows[stage.rows.len - 1].revision { return 5; }
            row.start += stage.raw.len; row.end += stage.raw.len;
            row.key += stage.raw.len; row.stop += stage.raw.len;
            stage.rows.push(row);
        }
    }
    if !matched || id.cluster != s.cluster { return 2; }
    if canceled || compacted > 0 { s.w.compacted = compacted; return 3; }
    if created == s.w.created || (created && (more || stage.rows.len != 0)) { return 8; }
    if (more || before != 0) && stage.rows.len == before { return 8; }
    if before != 0 && (stage.source.member != id.member || stage.source.term != id.term || stage.source.revision != id.revision) { return 2; }
    if stage.rows.len != 0 && stage.rows[stage.rows.len - 1].revision > id.revision { return 5; }
    stage.raw.append(msg); stage.source = id; stage.created = created; stage.fragments += 1;
    return if more { 14 } else { 0 };
}
fn secure_prefix_next(s: SecureStream&, ms: i64, revision: i64&, batch: PrefixBatch&) -> i64 {
    let until = h2::deadline(ms);
    if !s.prefix || s.w.fd <= 0 || until == 0 || revision < 0 { return 1; }
    var stage = PrefixBatch { .. };
    let rc = prefix_receive(s, until, revision, stage);
    if rc != 0 {
        let compacted = s.w.compacted; reset_stream(s); s.w.compacted = compacted; return rc;
    }
    batch.raw.clear(); batch.raw.append(stage.raw); batch.rows.clear(); batch.rows.append(stage.rows);
    batch.source = stage.source; batch.created = stage.created; batch.fragments = stage.fragments;
    if batch.rows.len > 0 { revision = batch.rows[batch.rows.len - 1].revision; }
    s.w.created = true; return 0;
}
fn prefix_receive(s: SecureStream&, until: i64, previous: i64, stage: PrefixBatch&) -> i64 {
    for step in 8192 {
        if s.pending.len >= 5 {
            if s.pending[0] != 0 { return 8; }
            var n = 0; for j in 4 { n = n * 256 + s.pending[1 + j]; }
            if n > 4194304 - stage.raw.len { return 8; }
            if s.pending.len >= 5 + n {
                let rc = prefix_piece(s, s.pending[5..5 + n], previous, stage);
                if rc != 0 && rc != 14 { return rc; }
                let tail = str(s.pending[5 + n..]); s.pending.clear(); s.pending.append(tail);
                if rc == 0 { return 0; }
                continue;
            }
        }
        let rc = stream_frame(s.io, s.w, until, s.pending, false);
        if rc != 0 { return rc; }
    }
    return 8;
}
fn secure_pair(fd: i64, auth: const Credentials&, key: const u8[:], expected: i64, value: const u8[:], other: const u8[:], second: const u8[:], ms: i64, prior: Identity&) -> i64 {
    if key.len == 0 || key.len > 4096 || other.len == 0 || other.len > 4096 || key == other || expected < 0 || value.len > 16370 || second.len > 16370 || prior.cluster == 0 || prior.revision < 0 { return 1; }
    var compare = str("\x10\x02"); blob(compare, 26, key); compare.push(48); codec_protobuf::put(compare, expected as u64);
    var msg = str(""); blob(msg, 10, compare); write_op(msg, key, value); write_op(msg, other, second);
    var raw = str(""); let rc = secure_rpc(fd, auth, "/etcdserverpb.KV/Txn", msg, ms, raw);
    if rc != 0 { return rc; }
    return accept_pair(raw, expected, prior);
}
fn accept_pair(raw: const u8[:], expected: i64, prior: Identity&) -> i64 {
    var fs: codec_protobuf::Field[>..] = []; var pos = 0;
    if codec_protobuf::parse_message(raw, 0, fs, pos) != 0 { return 1; }
    var id = Identity { .. }; var ok = false; var count = 0; var revision = 0;
    for f in fs {
        if f.number == 1 {
            if f.wire != 2 || id.cluster != 0 || !parse_identity(raw[f.payload..f.stop], id) { return 1; }
        } else if f.number == 2 {
            if f.wire != 0 || ok || f.bits != 1 { return 1; }
            ok = true;
        } else if f.number == 3 {
            var op: codec_protobuf::Field[>..] = []; let part = raw[f.payload..f.stop];
            if f.wire != 2 || !fields(part, op) || op.len != 1 || op[0].number != 2 || op[0].wire != 2 { return 1; }
            let rv = header_revision_of_put(part[op[0].payload..op[0].stop]);
            if rv <= 0 || (count != 0 && rv != revision) { return 1; }
            revision = rv; count += 1;
        } else { return 1; }
    }
    if id.cluster == 0 || id.cluster != prior.cluster { return 2; }
    if id.term < prior.term || id.revision < prior.revision { return 5; }
    if !ok { return if count == 0 { 7 } else { 1 }; }
    if count != 2 || revision != id.revision || revision <= prior.revision || revision <= expected { return 1; }
    prior = id; return 0;
}
fn header_revision_of_put(raw: const u8[:]) -> i64 {
    var fs: codec_protobuf::Field[>..] = [];
    if !fields(raw, fs) || fs.len != 1 || fs[0].number != 1 || fs[0].wire != 2 { return 0; }
    return header_revision(raw[fs[0].payload..fs[0].stop]);
}

struct ListCursor {
    cluster:   u64,
    prefix:    u8[..4096],
    revision:  i64        = 0,
    remaining: i64        = -1,
    next_key:  u8[..4097] = "",
    done:      bool       = false,
}
fn list_bounds(cursor: const ListCursor&, limit: i64, start: u8[>..]&, end: u8[>..]&) -> bool {
    if cursor.cluster == 0 || cursor.done || limit < 1 || limit > 256 || !prefix_end(cursor.prefix, end) { return false; }
    if cursor.revision == 0 {
        if cursor.next_key.len != 0 || cursor.remaining != -1 { return false; }
        start.append(cursor.prefix);
    } else {
        let n = cursor.next_key.len;
        if cursor.revision < 1 || cursor.remaining <= 0 || n <= cursor.prefix.len || cursor.next_key[n - 1] != 0 || cursor.next_key[..cursor.prefix.len] != cursor.prefix[..] { return false; }
        start.append(cursor.next_key);
    }
    return true;
}
fn accept_list(cursor: ListCursor&, limit: i64, reply: const u8[:], rows: Entry[>..]&) -> i64 {
    var start = str(""); var end = str("");
    if !list_bounds(cursor, limit, start, end) { return 1; }
    var meta = PageMeta { .. }; var page: Entry[>..] = []; var header = cursor.revision;
    let rc = decode_page(start, end, reply, page, header, meta, limit);
    if rc != 0 { return rc; }
    if meta.id.cluster != cursor.cluster { return 2; }
    if cursor.remaining >= 0 && cursor.remaining != meta.total { return 5; }
    let snap = if cursor.revision == 0 { header } else { cursor.revision };
    for row in page { if row.modified > snap || row.key_end - row.key > 4096 { return 5; } }
    var next = str("");
    if meta.more {
        let last = page[page.len - 1];
        next.append(reply[last.key..last.key_end]); next.push(0);
    }
    cursor.next_key = next; cursor.done = !meta.more; cursor.remaining = meta.total - page.len; cursor.revision = snap;
    rows.clear(); rows.append(page); return 0;
}
fn secure_list(fd: i64, auth: const Credentials&, limit: i64, ms: i64, cursor: ListCursor&, rows: Entry[>..]&, raw: u8[>..]&) -> i64 {
    var start = str(""); var end = str("");
    if !list_bounds(cursor, limit, start, end) { return 1; }
    var input = str(""); blob(input, 10, start); blob(input, 18, end);
    input.push(24); codec_protobuf::put(input, limit as u64);
    if cursor.revision > 0 { input.push(32); codec_protobuf::put(input, cursor.revision as u64); }
    var reply = str("");
    let rc = secure_rpc(fd, auth, "/etcdserverpb.KV/Range", input, ms, reply);
    if rc != 0 { return rc; }
    let accepted = accept_list(cursor, limit, reply, rows);
    if accepted != 0 { return accepted; }
    raw.clear(); raw.append(reply); return 0;
}

// The local etcd name survives changes to the server's requested node name.
fn server_label(node: const u8[:]) -> bool {
    if node.len == 0 || node.len > 246 || node[0] == 46 || node[node.len - 1] == 46 { return false; }
    for label in split(node, 46) {
        if label.len == 0 || label.len > 63 || label[0] == 45 || label[label.len - 1] == 45 { return false; }
        for c in label { if !ascii::is_digit(c) && (c < 97 || c > 122) && c != 45 { return false; } }
    }
    return true;
}
fn stored_member(name: const u8[:]) -> bool {
    if name.len < 10 || name.len > 255 || name[name.len - 9] != 45 || !server_label(name[..name.len - 9]) { return false; }
    for c in name[name.len - 8..] { if !ascii::is_digit(c) && (c < 97 || c > 102) { return false; } }
    return true;
}
fn choose_member(node: const u8[:], prior: const u8[:], exists: bool, force: bool, uuid: const u8[:], out: u8[>..]&) -> i64 {
    var name = str("");
    if exists && !force {
        if !stored_member(prior) { return 14; }
        name.append(prior);
    } else {
        if !server_label(node) { return 14; }
        var bytes: u8[16] = [0; 16];
        if !etcd_uuid::parse_uuid(uuid, bytes) || (bytes[6] >> 4) != 4 || (bytes[8] & 192) != 128 { return 17; }
        var canonical = str("");
        if !etcd_uuid::render(bytes, canonical) { return 17; }
        format(name, node, "-", canonical[..8]);
    }
    out.clear(); out.append(name);
    return 0;
}
fn private_directory(path: const u8[:]) -> bool {
    let kind = stat_kind(path, false);
    if kind != 0 { return kind == 2; }
    return make_dir(path) && stat_kind(path, false) == 2 && chmod(path, 448);
}
fn local_member(root: const u8[:], node: const u8[:], disabled: bool, force: bool, out: u8[>..]&, wait_ms: i64 = 3000) -> i64 {
    if disabled { return 0; }
    if root.len == 0 || contains(root, 0) || root.len > 3800 || stat_kind(root, false) != 2 || wait_ms < 0 || wait_ms > 30000 { return 15; }
    let guard_path = str(root, "/.etcd-name.lock");
    let until = clock_ns() + wait_ms * 1000000;
    let token = str("pid-", getpid());
    while !symlink(token, guard_path) {
        if stat_kind(guard_path, false) == 0 && clock_ns() >= until { return 15; }
        if clock_ns() >= until { return 16; }
        sleep_ms(2);
    }
    defer delete_file(guard_path);
    let db = str(root, "/db"); let dir = str(db, "/etcd"); let file = str(dir, "/name");
    if stat_kind(db, false) > 0 && stat_kind(db, false) != 2 { return 15; }
    if stat_kind(dir, false) > 0 && stat_kind(dir, false) != 2 { return 15; }
    let kind = stat_kind(file, false);
    if kind != 0 && kind != 1 { return 15; }
    var prior = str(""); var uuid = str(""); var next = str("");
    if kind == 1 && !force {
        if stat_size(file, false) > 255 || !read_file(file, prior) { return 15; }
    } else {
        if !server_label(node) { return 14; }
        if !etcd_uuid::new_v4(uuid) { return 17; }
    }
    let rc = choose_member(node, prior, kind == 1, force, uuid, next);
    if rc != 0 { return rc; }
    if kind == 0 || force {
        if !private_directory(db) || !private_directory(dir) || !etcd_atomic::replace_mode(file, next, 255, 384, false) { return 15; }
    }
    out.clear(); out.append(next); return 0;
}
