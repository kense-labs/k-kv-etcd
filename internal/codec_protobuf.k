namespace codec_protobuf;
import std;
struct Field { number: i64, wire: i64, start: i64, payload: i64, stop: i64, bits: u64, depth: i64 }
fn protobuf_diagnostic(rc: i64) -> const u8[:] { if rc == 0 { return "ok"; } if rc == 1 { return "short read"; } if rc == 2 { return "varint overflow"; } if rc == 3 { return "invalid tag"; } if rc == 4 { return "group mismatch"; } return "group depth exceeded"; }
fn read_uint(s: const u8[:], p: i64&, v: u64&) -> i64 {
    v = 0;
    for i in 10 {
        if p == s.len { return 1; } let c = s[p]; if i == 9 && c > 1 { return 2; } p += 1;
        v |= ((c & 127) as u64) << (7 * i); if c < 128 { return 0; }
    }
    return 2;
}
fn parse_message(s: const u8[:], limit: i64, out: Field[>..]&, p: i64&) -> i64 {
    var groups: i64[>..] = []; var fields: Field[>..] = []; p = 0;
    while p < s.len {
        let start = p; var tag: u64 = 0; let rc = read_uint(s, p, tag); if rc != 0 { return rc; }
        if tag < 8 || tag > 4294967295 || (tag & 7) > 5 { p = start; return 3; }
        let wire = (tag & 7) as i64; let id = (tag >> 3) as i64; var payload = p; var bits: u64 = 0; var depth = groups.len;
        if wire == 0 || wire == 2 {
            let status = read_uint(s, p, bits); if status != 0 { return status; }
            if wire == 2 { payload = p; if bits > ((s.len - p) as u64) { p = s.len; return 1; } p += bits as i64; }
        } else if wire == 3 {
            if depth >= limit { p = start; return 5; } groups.push(id);
        } else if wire == 4 {
            if depth == 0 || groups[depth - 1] != id { p = start; return 4; } depth -= 1; groups.pop();
        } else {
            let width = if wire == 1 { 8 } else { 4 }; if width > s.len - p { p = s.len; return 1; }
            for i in width { bits |= (s[p] as u64) << (8 * i); p += 1; }
        }
        fields.push(Field { number: id, wire: wire, start: start, payload: payload, stop: p, bits: bits, depth: depth });
    }
    if groups.len != 0 { return 4; } out.append(fields); return 0;
}
fn put(out: u8[>..]&, value: u64) { var v = value; while v >= 128 { out.push(((v & 127) | 128) as u8); v >>= 7; } out.push(v as u8); }
fn encode_message(src: const u8[:], fields: const Field[:], out: u8[>..]&) -> bool {
    var buf = str(""); var groups: i64[>..] = [];
    for f in fields {
        if f.number < 1 || f.number > 536870911 || f.wire < 0 || f.wire > 5 { return false; }
        put(buf, (f.number * 8 + f.wire) as u64);
        if f.wire == 0 { put(buf, f.bits); }
        else if f.wire == 2 {
            if f.payload < 0 || f.stop < f.payload || f.stop > src.len { return false; }
            put(buf, (f.stop - f.payload) as u64); buf.append(src[f.payload..f.stop]);
        } else if f.wire == 3 { groups.push(f.number); }
        else if f.wire == 4 { if groups.len == 0 || groups[groups.len - 1] != f.number { return false; } groups.pop(); }
        else { if f.wire == 5 && f.bits > 4294967295 { return false; } let width = if f.wire == 5 { 4 } else { 8 }; for i in width { buf.push(((f.bits >> (8 * i)) & 255) as u8); } }
    }
    if groups.len != 0 { return false; } out.append(buf); return true;
}
