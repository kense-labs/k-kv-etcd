import os;
import std;
import net;
import kv_etcd from "..";
fn main() {
    local_member_checks();
    var packet = str("");
    assert(kv_etcd::secure_packet("localhost", 2379, "/etcdserverpb.KV/Put", "value", packet));
    assert(packet[48..50] == "\x83\x87" && packet[packet.len - 10..] == "\0\0\0\0\x05value");
    let auth = kv_etcd::Credentials { "localhost", 2379, "", "", "", 0 };
    var before = kv_etcd::Identity { 9, 3, 2, 2 };
    assert(kv_etcd::secure_put(-1, auth, "key", "v", 500, before) == 1 && before.revision == 2);
    assert(kv_etcd::accept_write("\x0a\x08\x08\x09\x10\x07\x18\x03\x20\x02", before) == 0 && before.revision == 3 && before.member == 7);
    secure_stream_checks();
    prefix_checks();
    snapshot_checks();
    lease_checks();
    stream_checks();
    member_checks();
    cluster_reads();
    conditional();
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
    transport(); range_checks();
    print("E2E OK");
}
fn transport() {
    let l = net::listen_tcp("127.0.0.1", 0); assert(l > 0); defer net::close(l);
    let fd = net::connect_tcp("127.0.0.1", net::local_port(l), 1000); assert(fd > 0); defer net::close(fd);
    let peer = net::accept(l, 1000); assert(peer > 0); defer net::close(peer);
    var w = kv_etcd::Watch { .. }; var pending = str(""); var c = kv_etcd::Cursor { .. }; var out = str("prior");
    assert(kv_etcd::start_watch(fd, "k", 1, 1000, w) == 0);
    // One gRPC header split over DATA frames, followed by a coalesced event.
    let headers = "\0\0\0\x04\0\0\0\0\0\0\0\x0e\x01\x04\0\0\0\x01\x88\x5f\x8b\x1d\x75\xd0\x62\x0d\x26\x3d\x4c\x4d\x65\x64";
    let a = "\0\0\x02\0\0\0\0\0\x01\0\0";
    let b = "\0\0\x1a\0\0\0\0\0\x01\0\0\x04\x10\x01\x18\x01\0\0\0\0\x0e\x10\x01\x5a\x0a\x12\x08\x0a\x01k\x18\x01\x2a\x01v";
    assert(net::write_all(peer, str(headers, a, b)));
    assert(kv_etcd::next_watch(w, 1000, pending, c, out) == 0 && w.created && c.revision == 0 && pending.len == 19);
    assert(kv_etcd::next_watch(w, 1000, pending, c, out) == 0 && c.revision == 1 && out[..] == "v" && pending.len == 0);
    assert(net::write_all(peer, "\0\0\x04\0\0\0\0\0\x01\0\0\0\0") && net::shutdown_write(peer));
    assert(kv_etcd::next_watch(w, 1000, pending, c, out) == 6 && c.revision == 1 && out[..] == "v");
}
fn range_checks() {
    let raw = "\x0a\x02\x18\x07\x12\x05\x0a\x01a\x18\x02\x12\x08\x0a\x01b\x18\x03\x2a\x01x\x20\x02";
    var rows: kv_etcd::Entry[>..] = []; var revision = 1;
    assert(kv_etcd::decode_range("a", "c", raw, rows, revision) == 0 && rows.len == 2 && revision == 7);
    assert(kv_etcd::decode_range("a", "b", raw, rows, revision) == 2 && rows.len == 2 && revision == 7);
    assert(kv_etcd::decode_range("a", "c", str(raw, "\x20\x02"), rows, revision) == 1 && rows.len == 2 && revision == 7);
    assert(kv_etcd::decode_range("a", "", "\x0a\x02\x18\x08", rows, revision) == 0 && rows.len == 0 && revision == 8);
}
fn conditional() {
    var msg = str("unchanged");
    assert(kv_etcd::encode_compare("k", 0, "", true, msg) == 1);
    assert(kv_etcd::encode_compare("k", -1, "v", false, msg) == 1);
    assert(kv_etcd::encode_compare("", 0, "v", false, msg) == 1);
    assert(kv_etcd::encode_compare("k", 1, "v", true, msg) == 1 && msg[..] == "unchanged");
    assert(kv_etcd::encode_compare("k", 0, "v", false, msg) == 0);
    assert(msg[..] == "\x0a\x07\x10\x02\x1a\x01k\x30\0\x12\x08\x12\x06\x0a\x01k\x12\x01v\x1a\x05\x0a\x03\x0a\x01k");
    assert(kv_etcd::encode_compare("k", 128, "", true, msg) == 0);
    assert(msg[..] == "\x0a\x08\x10\x02\x1a\x01k\x30\x80\x01\x12\x05\x1a\x03\x0a\x01k\x1a\x05\x0a\x03\x0a\x01k");
    let del = "\x0a\x02\x18\x09\x10\x01\x1a\x08\x1a\x06\x0a\x02\x18\x09\x10\x01";
    var rv = 6;
    for i in del.len { assert(kv_etcd::decode_compare("k", 5, true, del[..i], rv) != 0 && rv == 6); }
    assert(kv_etcd::decode_compare("k", 5, true, del, rv) == 0 && rv == 9);
    var duplicate = str(del); duplicate.append(del[6..]);
    assert(kv_etcd::decode_compare("k", 5, true, duplicate, rv) == 1 && rv == 9);
    var large = str(""); for j in 16370 { large.push(1); }
    assert(kv_etcd::encode_compare("k", 0, large, false, msg) == 1);
    assert(kv_etcd::encode_compare("k", 0, "", false, msg) == 0);
}
fn cluster_reads() {
    let high = "\xff\xff\xff\xff\xff\xff\xff\xff\xff\x01";
    var header = str("\x0a\x1a\x08", high, "\x10", high, "\x18\x09\x20\x07");
    var msg = str(header, "\x20", high, "\x28\x20\x30\x07\x38\x1f");
    var state = kv_etcd::Status { .. };
    assert(kv_etcd::decode_status(msg, state) == 0 && state.leader == state.node.member && state.leader == state.node.cluster && state.node.cluster > 9223372036854775807);
    for i in msg.len {
        var prior = kv_etcd::Status { leader: 9, .. };
        assert(kv_etcd::decode_status(msg[..i], prior) != 0 && prior.leader == 9);
    }
    var point = kv_etcd::ReadPoint { cluster: state.node.cluster, .. }; var value = str("old");
    header.append("\x12\x05\x0a\x01k\x18\x06\x20\x01");
    assert(kv_etcd::accept_read("k", header, 1, point, value) == 0 && point.revision == 9 && point.modified == 6 && point.index == 1 && value.len == 0);
    value.append("keep");
    assert(kv_etcd::accept_read("k", "\x0a\x08\x08\x01\x10\x02\x18\x0a\x20\x08", 0, point, value) == 2);
    let invalid = [kv_etcd::Endpoint { "127.0.0.1", 0 }];
    assert(kv_etcd::read_cluster(invalid, "k", 100, point, value) == 1);
    assert(point.revision == 9 && point.modified == 6 && point.term == 7 && point.member == state.node.member && value[..] == "keep");
}
fn member_checks() {
    let high = "\xff\xff\xff\xff\xff\xff\xff\xff\xff\x01";
    var msg = str("\x0a\x06\x08\x01\x10\x01\x20\x02");
    kv_etcd::blob(msg, 18, "\x08\x01\x12\x01a\x1a\x0ahttp://a:1");
    var item = str("\x08"); item.append(high); item.append("\x1a\x0ahttp://b:2\x1a\x0ahttp://c:3\x28\x01");
    kv_etcd::blob(msg, 18, item);
    var view = kv_etcd::Membership { .. };
    assert(kv_etcd::accept_members("MemberList", 0, "", msg, view) == 0);
    let id: u64 = 18446744073709551615;
    assert(view.members.len == 2 && view.members[1].id == id && view.members[1].peer_count == 2);
    var out = str("old");
    assert(!kv_etcd::member_request("MemberRemove", 1, "", view, out));
    assert(!kv_etcd::member_request("MemberPromote", id, "", view, out));
    assert(!kv_etcd::member_request("MemberPromote", 3, "", view, out));
    assert(!kv_etcd::member_request("MemberAdd", 0, "http://c:3", view, out));
    assert(!kv_etcd::member_request("MemberUpdate", id, "http://b:65536", view, out) && out[..] == "old");
    msg[3] = 2;
    assert(kv_etcd::accept_members("MemberList", 0, "", msg, view) == 2);
    msg[3] = 1;
    for i in 2 { let duplicate = if i == 0 { "\x08\x01\x1a\x0ahttp://d:4" } else { "\x08\x03\x1a\x0ahttp://c:3" };
        var bad = str(msg); kv_etcd::blob(bad, 18, duplicate);
        assert(kv_etcd::accept_members("MemberList", 0, "", bad, view) != 0);
        assert(view.source.cluster == 1 && view.members.len == 2 && view.members[1].id == id && view.members[1].learner);
    }
}

fn data_frame(bytes: const u8[:]) -> u8[>..] {
    var frame = str("\0"); frame.push((bytes.len >> 8) as u8); frame.push((bytes.len & 255) as u8);
    frame.append("\0\0\0\0\0\x01"); frame.append(bytes); return frame;
}
fn snapshot_checks() {
    let headers = "\0\0\0\x04\0\0\0\0\0\0\0\x0e\x01\x04\0\0\0\x01\x88\x5f\x8b\x1d\x75\xd0\x62\x0d\x26\x3d\x4c\x4d\x65\x64";
    let digest = "\xad\x7f\xac\xb2\x58\x6f\xc6\xe9\x66\xc0\x04\xd7\xd1\xd1\x6b\x02\x4f\x58\x05\xff\x7c\xb4\x7c\x7a\x85\xda\xbd\x8b\x48\x89\x2c\xa7";
    let trailer = "\0\0\x0f\x01\x05\0\0\0\x01\0\x0bgrpc-status\x01";
    let listener = net::listen_tcp("127.0.0.1", 0); assert(listener > 0); defer net::close(listener);
    var page: u8[4096] = [0; 4096];
    for i in 10 {
        let fd = net::connect_tcp("127.0.0.1", net::local_port(listener), 500); assert(fd > 0); defer net::close(fd);
        let peer = net::accept(listener, 500); assert(peer > 0); defer net::close(peer);
        var packet = str("\0\0\0\x10\x03\x1a\x80\x20", page);
        let seal = str("\0\0\0\0\x22\x1a\x20", digest);
        if i != 1 { packet.append(seal); }
        if i == 2 { packet[packet.len - 1] ^= 1; }
        if i == 3 { packet.append(seal); }
        if i == 4 { packet.push(0); }
        if i == 5 { packet[0] = 1; }
        if i == 6 { packet[3] = 255; }
        var wire = str(headers, data_frame(packet[..2]), data_frame(packet[2..31]), data_frame(packet[31..]));
        if i != 7 { wire.append(trailer); wire.push(if i == 8 { '7' } else { '0' }); }
        if i == 9 { wire.pop(); }
        assert(net::write_all(peer, wire) && net::shutdown_write(peer));
        var receipt = kv_etcd::Snapshot { bytes: 77, .. }; var out = str("");
        let code = kv_etcd::snapshot_stream(fd, 1000, 4096, out, receipt);
        if i == 0 { assert(code == 0 && out.len == 4128 && out[..4096] == page[..] && out[4096..] == digest && receipt.sealed && receipt.bytes == 4096 && receipt.hash[..] == digest); }
        else { assert(code != 0 && out.len == 0 && receipt.bytes == 77 && !receipt.sealed); }
    }
}
fn lease_checks() {
    let headers = "\0\0\0\x04\0\0\0\0\0\0\0\x0e\x01\x04\0\0\0\x01\x88\x5f\x8b\x1d\x75\xd0\x62\x0d\x26\x3d\x4c\x4d\x65\x64";
    let listener = net::listen_tcp("127.0.0.1", 0); assert(listener > 0); defer net::close(listener);
    for i in 6 {
        let fd = net::connect_tcp("127.0.0.1", net::local_port(listener), 1000); assert(fd > 0); defer net::close(fd);
        let peer = net::accept(listener, 1000); assert(peer > 0); defer net::close(peer);
        var msg = str("\0\0\0\0\x19\x0a\x08\x08\x01\x10\x02\x18\x03\x20\x04\x10\x09\x18\x01\x20\x05\x2a\x04k\0ey\x2a\x01z");
        if i == 1 { msg[16] = 8; }
        if i == 2 { msg[8] = 2; }
        if i == 3 { msg.pop(); }
        var wire = str(headers, data_frame(msg[..3]), data_frame(msg[3..]));
        if i != 4 { wire.append("\0\0\x0f\x01\x05\0\0\0\x01\0\x0bgrpc-status\x01"); wire.push(if i == 5 { '7' } else { '0' }); }
        assert(net::write_all(peer, wire) && net::shutdown_write(peer));
        var state = kv_etcd::Lease { source: kv_etcd::Identity { cluster: 1, .. }, id: 99, .. };
        var keys: kv_etcd::LeaseKey[>..] = []; var raw = str("old");
        let rc = kv_etcd::lease_ttl(fd, 9, 1000, state, keys, raw);
        if i == 0 { assert(rc == 0 && state.id == 9 && state.ttl == 1 && keys.len == 2 && raw[keys[0].start..keys[0].stop] == "k\0ey"); }
        else { assert(rc != 0 && state.id == 99 && keys.len == 0 && raw[..] == "old"); }
    }
}
fn stream_checks() {
    let headers = "\0\0\x06\x04\0\0\0\0\0\0\x04\0\0\0\x07\0\0\x0e\x01\x04\0\0\0\x01\x88\x5f\x8b\x1d\x75\xd0\x62\x0d\x26\x3d\x4c\x4d\x65\x64";
    let packet = "\0\0\0\0\x0e\x0a\x08\x08\x01\x10\x02\x18\x03\x20\x04\x10\x09\x18\x06";
    let listener = net::listen_tcp("127.0.0.1", 0); assert(listener > 0); defer net::close(listener);
    for i in 9 {
        let fd = net::connect_tcp("127.0.0.1", net::local_port(listener), 1000); assert(fd > 0); defer net::close(fd);
        let peer = net::accept(listener, 1000); assert(peer > 0); defer net::close(peer);
        var ch = kv_etcd::Watch { fd: fd, .. }; var lease = kv_etcd::Lease { .. };
        let first = str(headers, data_frame(packet[..3]), data_frame(packet[3..]));
        assert(net::write_all(peer, first));
        assert(kv_etcd::pulse(ch, 9, 1, 1000, lease) == 0 && lease.ttl == 6 && ch.window == 0 && ch.connection == 65528);
        var wire = str("\0\0\x04\x08\0\0\0\0\x01\0\0\0\x07");
        var second = str(packet); second[16] = 10;
        if i == 1 { wire[12] = 0; }
        if i == 2 { wire.clear(); }
        if i == 3 { second[16] = 9; }
        if i == 4 { second[8] = 2; }
        if i == 5 { second[0] = 1; }
        if i == 6 { second.append(packet); }
        if i == 7 { second.pop(); }
        if i == 8 { wire.append("\0\0\x04\x08\0\0\0\0\0\x7f\xff\xff\xff"); }
        wire.append(data_frame(second)); assert(net::write_all(peer, wire) && net::shutdown_write(peer));
        let rc = kv_etcd::pulse(ch, 10, 1, 1000, lease);
        if i == 0 { assert(rc == 0 && lease.id == 10 && ch.window == 0 && ch.connection == 65521); }
        else { assert(rc != 0 && lease.id == 9 && lease.ttl == 6); }
    }
}

fn secure_stream_checks() {
    var stream = kv_etcd::SecureStream { .. };
    stream.w = kv_etcd::Watch { fd: 1, key: "k", .. }; stream.floor = 3; stream.cluster = 9;
    let head = "\x0a\x08\x08\x09\x10\x07\x18\x04\x20\x02\x10\x01";
    stream.pending.append("\0\0\0\0\x0e"); stream.pending.append(head); stream.pending.append("\x18\x01");
    stream.pending.append("\0\0\0\0\x23"); stream.pending.append(head);
    stream.pending.append("\x5a\x0a\x12\x08\x0a\x01k\x18\x03\x2a\x01v\x5a\x09\x08\x01\x12\x05\x0a\x01k\x18\x04");
    var cursor = kv_etcd::Cursor { 2, true }; var data = str("previous");
    assert(kv_etcd::secure_next(stream, 500, cursor, data) == 0 && cursor.revision == 2 && data[..] == "previous");
    assert(kv_etcd::secure_next(stream, 500, cursor, data) == 0 && cursor.revision == 3 && data[..] == "v");
    assert(kv_etcd::secure_next(stream, 500, cursor, data) == 0 && cursor.revision == 4 && !cursor.exists && data.len == 0);
    stream.pending.append("\0\0\0\0\x10"); stream.pending.append(head); stream.pending.append("\x20\x01\x28\x04");
    assert(kv_etcd::secure_next(stream, 500, cursor, data) == 3 && stream.w.compacted == 4 && stream.w.fd == 0 && cursor.revision == 4);
}

fn prefix_checks() {
    var cursor = kv_etcd::ListCursor { 9, "p", .. }; var rows: kv_etcd::Entry[>..] = [];
    let first = "\x0a\x08\x08\x09\x10\x07\x18\x03\x20\x02\x12\x06\x0a\x02pa\x18\x02\x18\x01\x20\x02";
    let last = "\x0a\x08\x08\x09\x10\x07\x18\x05\x20\x02\x12\x06\x0a\x02pb\x18\x03\x20\x01";
    assert(kv_etcd::accept_list(cursor, 1, first, rows) == 0 && cursor.revision == 3 && cursor.next_key[..] == "pa\0");
    assert(kv_etcd::accept_list(cursor, 1, first, rows) != 0 && cursor.remaining == 1 && rows[0].modified == 2);
    assert(kv_etcd::accept_list(cursor, 1, last, rows) == 0 && cursor.done && cursor.revision == 3);
    var s = kv_etcd::SecureStream { .. }; s.w = kv_etcd::Watch { fd: 1, key: "p", created: true, .. };
    s.cluster = 9; s.floor = 4; s.prefix = true;
    let head = "\x0a\x08\x08\x09\x10\x07\x18\x05\x20\x02\x10\x01";
    s.pending.append("\0\0\0\0\x18"); s.pending.append(head); s.pending.append("\x38\x01\x5a\x08\x12\x06\x0a\x02pa\x18\x04");
    s.pending.append("\0\0\0\0\x16"); s.pending.append(head); s.pending.append("\x5a\x08\x12\x06\x0a\x02pb\x18\x04");
    var batch = kv_etcd::PrefixBatch { .. }; var rev = cursor.revision;
    assert(kv_etcd::secure_prefix_next(s, 1000, rev, batch) == 0 && batch.rows.len == 2 && batch.fragments == 2 && rev == 4);
    assert(batch.raw[batch.rows[1].key..batch.rows[1].stop] == "pb");
    s.pending.append("\0\0\0\0\x18"); s.pending.append(head); s.pending.append("\x38\x01\x5a\x08\x12\x06\x0a\x02pa\x18\x05");
    s.pending.append("\x01\0\0\0\0");
    assert(kv_etcd::secure_prefix_next(s, 1000, rev, batch) == 8 && s.w.fd == 0 && rev == 4 && batch.rows.len == 2 && batch.rows[0].revision == 4);
}
fn local_member_checks() {
    var tmp = str(""); assert(temp_dir(tmp));
    let dir = str(tmp, "/member-", clock_ns()); let db = str(dir, "/db");
    let store = str(db, "/etcd"); let path = str(store, "/name");
    let lock = str(dir, "/.etcd-name.lock");
    var out = str("prior");
    assert(kv_etcd::local_member(dir, "", true, true, out) == 0 && !is_dir(dir) && out[..] == "prior");
    assert(make_dir(dir));
    assert(kv_etcd::local_member(dir, "", false, false, out) == 14 && !is_dir(db));
    assert(symlink("other", lock));
    assert(kv_etcd::local_member(dir, "first", false, false, out, 0) == 16 && out[..] == "prior" && delete_file(lock));
    assert(kv_etcd::local_member(dir, "node-1.lab", false, false, out) == 0 && starts_with(out, "node-1.lab-") && out.len == 19);
    var saved = str(""); assert(read_file(path, saved) && saved[..] == out[..]);
    assert(stat_mode(path, false) == 384 && stat_mode(store, false) == 448 && stat_mode(db, false) == 448);
    assert(kv_etcd::local_member(dir, "node-2", false, false, out) == 0 && out[..] == saved[..]);
    assert(kv_etcd::local_member(dir, "bad/name", false, true, out) == 14 && out[..] == saved[..]);
    assert(write_file(path, "incomplete"));
    assert(kv_etcd::local_member(dir, "node-2", false, false, out) == 14 && out[..] == saved[..]);
    assert(chmod(path, 420) && kv_etcd::local_member(dir, "node-2", false, true, out) == 0 && starts_with(out, "node-2-"));
    assert(stat_mode(path, false) == 384 && delete_file(path));
    assert(symlink("other", path));
    assert(kv_etcd::local_member(dir, "node-3", false, true, out) == 15 && starts_with(out, "node-2-"));
    assert(delete_file(path) && delete_dir(store) && delete_dir(db) && delete_dir(dir));
}
