import std;
import kv_etcd from "..";
fn main() {
    let put = "\x5a\x0a\x12\x08\x0a\x01k\x18\x01\x2a\x01v";
    let empty = "\x5a\x07\x12\x05\x0a\x01k\x18\x02";
    let del = "\x5a\x09\x08\x01\x12\x05\x0a\x01k\x18\x03";
    for j in 2 {
        var c = kv_etcd::Cursor { .. }; var b = str("");
        assert(kv_etcd::watch_key("k", 0, put, c, b) == 0 && b[..] == "v" && c.revision == 1);
        var batch = str(empty); batch.append(put);
        assert(kv_etcd::watch_key("k", 0, batch, c, b) == 5 && b[..] == "v" && c.revision == 1);
        assert(kv_etcd::watch_key("k", 0, "\x38\x01", c, b) == 4 && b[..] == "v");
        assert(kv_etcd::watch_key("k", 0, "\x28\x02", c, b) == 3 && b[..] == "v");
        assert(kv_etcd::watch_key("k", 0, empty, c, b) == 0 && c.exists && b.len == 0);
        assert(kv_etcd::watch_key("k", 0, del, c, b) == 0 && !c.exists && b.len == 0 && c.revision == 3);
        assert(kv_etcd::watch_key("k", 0, put, c, b) == 5 && !c.exists);
    }
    print("E2E OK");
}
