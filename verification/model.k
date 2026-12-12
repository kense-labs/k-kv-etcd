import std;
import kv_etcd from "..";
fn law(index: i64, expected: bool, actual: bool, post: bool) {
    print(index, " ", if expected { 1 } else { 0 }, " ", if actual { 1 } else { 0 }, " ", if post { 1 } else { 0 });
}
fn main() {
    var n = 0;
    for previous in 5 { for rev in 6 { for fault in 7 {
        var msg = str("\x10\x01\x5a\x0a\x12\x08\x0a\x01k\x18"); msg.push(rev as u8); msg.append("\x2a\x01v");
        if fault == 1 { msg[1] = 2; } if fault == 2 { msg[8] = 120; } if fault == 3 { msg.pop(); }
        if fault == 4 { msg.append("\x20\x01"); } if fault == 5 { msg.append("\x38\x01"); } if fault == 6 { msg.append("\x5a\0"); }
        var c = kv_etcd::Cursor { previous, false }; var b = str("old");
        let rc = kv_etcd::watch_key("k", 1, msg, c, b);
        let ok = fault == 0 && rev > previous;
        law(n, ok, rc == 0, if ok { c.exists && c.revision == rev && b[..] == "v" } else { !c.exists && c.revision == previous && b[..] == "old" }); n += 1;
    } } }
    for prior in 3 { for header in 4 { for mod in 4 { for fault in 7 {
        let old = prior * 2;
        var raw = str("\x0a\x02\x18"); raw.push(header as u8);
        raw.append("\x12\x08\x0a\x01k\x18"); raw.push(mod as u8);
        raw.append("\x2a\x01v\x20\x01");
        if fault == 1 { raw[8] = 120; }
        if fault == 2 { raw[15] = 2; }
        if fault == 3 { raw.append("\x18\x01"); }
        if fault == 4 { raw.append("\x20\x01"); }
        if fault == 5 { raw.pop(); }
        if fault == 6 { raw.append("\x12\x05\x0a\x01j\x18\x01"); raw[15] = 2; }
        var rows: kv_etcd::Entry[>..] = []; rows.push(kv_etcd::Entry { modified: 77, .. });
        var rv = old;
        let ok = kv_etcd::decode_range("a", "m", raw, rows, rv) == 0;
        let want = fault == 0 && header > 0 && header >= old && mod >= 1 && mod <= header;
        var post = rows.len == 1;
        if want { post = post && rv == header && rows[0].modified == mod && rows[0].key == 8 && rows[0].key_end == 9 && rows[0].value == 13 && rows[0].value_end == 14; }
        else { post = post && rv == old && rows[0].modified == 77; }
        law(n, want, ok, post); n += 1;
    } } } }
    for active in 2 { for prior in 3 { for mode in 8 {
        var w = kv_etcd::Watch { key: "k", created: active == 1, .. };
        var c = kv_etcd::Cursor { prior, true }; var b = str("old");
        let put = "\x5a\x0a\x12\x08\x0a\x01k\x18\x02\x2a\x01v";
        var msg = str("\x10\x01");
        if mode == 0 || mode == 2 { msg.append("\x18\x01"); }
        if mode == 1 || mode == 2 || mode == 3 { msg.append(put); }
        if mode == 3 { msg[1] = 2; }
        if mode == 4 { msg.append("\x20\x01\x28\x05"); }
        if mode == 5 { msg.append("\x38\x01"); }
        if mode == 6 { msg.append("\x18\x02"); }
        let rc = kv_etcd::consume_watch(w, msg, c, b);
        let changed = active == 1 && prior < 2 && mode == 1;
        let want = changed || (active == 0 && mode == 0) || (active == 1 && mode == 7);
        let post = c.exists && c.revision == (if changed { 2 } else { prior }) && b[..] == (if changed { "v" } else { "old" }) && w.created == (active == 1 || want) && w.compacted == (if mode == 4 { 5 } else { 0 });
        law(n, want, rc == 0, post); n += 1;
    } } }
    for i in 864 { txn(i); }
}
// Short, independent protobuf fixtures. Range failure distinguishes a missing
// key from an existing key whose last write was at revision one.
fn txn(i: i64) {
    let remove = i % 2 == 1; let expected = i / 2 % 3; let prior = i / 6 % 3;
    let rv = i / 18 % 4; let mode = i / 72;
    var outer = str("\x0a\x02\x18"); outer.push(rv as u8);
    let conflict = mode >= 7 && mode <= 9;
    var body = str("\x0a\x02\x18"); body.push((if mode == 2 { rv + 1 } else { rv }) as u8);
    if conflict {
        if mode != 8 { body.append("\x12\x05\x0a\x01"); body.push((if mode == 9 { 120 } else { 107 }) as u8); body.append("\x18\x01\x20\x01"); }
    } else {
        outer.append("\x10\x01");
        if mode == 5 { outer[5] = 2; }
        if mode == 6 { outer.append("\x10\x01"); }
        if remove { body.append("\x10\x01"); }
        if mode == 4 {
            if remove { body[5] = 2; } else { body.append("\x10\x01"); }
        }
        if mode == 3 { body.clear(); }
    }
    let kind = if conflict { 10 } else if mode == 10 { 34 } else if remove != (mode == 1) { 26 } else { 18 };
    outer.push(26); outer.push((body.len + 2) as u8); outer.push(kind as u8); outer.push(body.len as u8); outer.append(body);
    if mode == 11 { outer.pop(); }
    var revision = prior;
    let code = kv_etcd::decode_compare("k", expected, remove, outer, revision);
    let acceptable = (!remove || expected > 0) && rv > 0 && rv >= prior;
    let success = acceptable && mode == 0 && rv > expected;
    let lost = acceptable && ((mode == 7 && expected != 1) || (mode == 8 && expected != 0));
    let post = revision == (if success { rv } else { prior }) && (code == 7) == lost && (code == 0 || code == 1 || code == 5 || code == 7);
    law(594 + i, success, code == 0, post);
}
