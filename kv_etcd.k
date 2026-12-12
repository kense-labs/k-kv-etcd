namespace kv_etcd;
import std;
import .internal.codec_protobuf;
struct Cursor { revision: i64 = 0, exists: bool = false }
fn etcd_diagnostic(code: i64) -> const u8[:] {
    if code == 0 { return "ok"; } if code == 1 { return "bad request or protobuf"; } if code == 2 { return "wrong watch or key"; } if code == 3 { return "canceled or compacted"; } if code == 4 { return "fragment requires reassembly"; } return "stale revision";
}
fn fields(s: const u8[:], out: codec_protobuf::Field[>..]&) -> bool {
    var pos = 0; if codec_protobuf::parse_message(s, 0, out, pos) != 0 { return false; }
    var seen: i64 = 0;
    for f in out { if f.number < 11 { let bit = 1 << f.number; if (seen & bit) != 0 { return false; } seen |= bit; } }
    return true;
}
fn watch_key(key: const u8[:], id: i64, s: const u8[:], cursor: Cursor&, value: u8[>..]&) -> i64 {
    if key.len == 0 || id < 0 || cursor.revision < 0 || s.len > 4194304 { return 1; }
    var response: codec_protobuf::Field[>..] = []; if !fields(s, response) { return 1; }
    var watch:    i64                        = 0; var next = cursor.revision; var present = cursor.exists;
    var start = 0; var end = 0;
    for f in response {
        if f.number == 2 || f.number == 3 || f.number == 4 || f.number == 5 || f.number == 7 {
            if f.wire != 0 { return 1; }
            if f.number == 2 { watch = f.bits as i64; }
            if (f.number == 4 || f.number == 5) && f.bits != 0 { return 3; }
            if f.number == 7 && f.bits != 0 { return 4; }
        }
        if f.number == 11 {
            if f.wire != 2 { return 1; }
            let event = s[f.payload..f.stop]; var ev: codec_protobuf::Field[>..] = []; if !fields(event, ev) { return 1; }
            var removed = false; var revision: i64 = 0; var matched = false; start = 0; end = 0;
            for item in ev {
                if item.number == 1 { if item.wire != 0 || item.bits > 1 { return 1; } removed = item.bits == 1; }
                if item.number == 2 {
                    if item.wire != 2 { return 1; }
                    let kv = event[item.payload..item.stop]; var parts: codec_protobuf::Field[>..] = []; if !fields(kv, parts) { return 1; }
                    for part in parts {
                        if part.number == 1 { matched = part.wire == 2 && kv[part.payload..part.stop] == key; }
                        if part.number == 3 { if part.wire != 0 { return 1; } revision = part.bits as i64; }
                        if part.number == 5 { if part.wire != 2 { return 1; } start = f.payload + item.payload + part.payload; end = f.payload + item.payload + part.stop; }
                    }
                }
            }
            if !matched { return 2; }
            if revision <= next { return 5; }
            next = revision; present = !removed;
        }
    }
    if watch != id { return 2; }
    if next != cursor.revision {
        var copy = str(""); if present { copy.append(s[start..end]); }
        value.clear(); value.append(copy); cursor = Cursor { next, present };
    }
    return 0;
}
