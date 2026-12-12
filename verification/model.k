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
}
