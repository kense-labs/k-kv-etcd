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
    for i in 336 { read_point(i); }
    for i in 144 { member(i); }
    for i in 480 { membership(i); }
    snapshot_cases();
    lease_cases();
    renewal_cases();
    secure_cases();
    stream_cases();
    prefix_cases();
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

fn read_point(i: i64) {
    let cluster = i % 3; let term = i / 3 % 4; let revision = i / 12 % 4; let fault = i / 48;
    var msg = str("\x0a\x08\x08"); msg.push(cluster as u8); msg.append("\x10\x09\x18"); msg.push(revision as u8);
    msg.push(32); msg.push(term as u8);
    if fault != 1 { msg.append("\x12\x08\x0a\x01k\x18\x02\x2a\x01v\x20\x01"); }
    if fault == 2 { msg[5] = 0; }
    if fault == 3 { msg[14] = 120; }
    if fault == 4 { msg.pop(); }
    if fault == 5 { msg.append("\x18\x01"); }
    if fault == 6 { msg[16] = 4; }
    var point = kv_etcd::ReadPoint { 1, 4, 2, 2, 1, 5 }; var value = str("old");
    let ok = kv_etcd::accept_read("k", msg, 0, point, value) == 0;
    let want = cluster == 1 && term >= 2 && revision >= 2 && fault <= 1;
    let post = if want { point.cluster == 1 && point.member == 9 && point.term == (term as u64) && point.revision == revision && point.index == 0 && point.modified == (if fault == 1 { 0 } else { 2 }) && value[..] == (if fault == 1 { "" } else { "v" }) }
        else { point.cluster == 1 && point.member == 4 && point.term == 2 && point.revision == 2 && point.modified == 1 && point.index == 5 && value[..] == "old" };
    law(1458 + i, want, ok, post);
}
fn member(i: i64) {
    let commit = i % 3; let applied = i / 3 % 3; let learner = i / 9 % 2; let fault = i / 18;
    var msg = str("\x0a\x08\x08\x01\x10\x09\x18\x02\x20\x03\x20\x04\x28");
    msg.push(commit as u8); msg.append("\x30\x03\x38"); msg.push(applied as u8);
    msg.push(80); msg.push(learner as u8);
    if fault == 1 { msg[11] = 9; }
    if fault == 2 { msg[11] = 0; }
    if fault == 3 { msg[15] = 4; }
    if fault == 4 { msg.append("\x42\x01x"); }
    if fault == 5 { msg[19] = 2; }
    if fault == 6 { msg.append("\x20\x04"); }
    if fault == 7 { msg.pop(); }
    var state = kv_etcd::Status { leader: 42, applied: 7, .. };
    let ok = kv_etcd::decode_status(msg, state) == 0;
    let want = applied > 0 && applied <= commit && (fault == 0 || (fault == 1 && learner == 0));
    let post = if want { state.leader == (if fault == 0 { 4 } else { 9 }) && state.applied == (applied as u64) && state.committed == (commit as u64) && state.learner == (learner == 1) && state.node.cluster == 1 && state.node.term == 3 && state.node.member == 9 && state.node.revision == 2 }
        else { state.leader == 42 && state.applied == 7 && state.node.cluster == 0 && !state.learner };
    law(1794 + i, want, ok, post);
}

fn tagged(out: u8[>..]&, tag: u8, bytes: const u8[:]) {
    out.push(tag); out.push(bytes.len as u8); out.append(bytes);
}
fn membership(i: i64) {
    let which = i % 5; let cluster = 1 + i / 5 % 2; let term = 1 + i / 10 % 3;
    let fault = i / 30;
    let methods = ["MemberList", "MemberAdd", "MemberPromote", "MemberUpdate", "MemberRemove"];
    let method = methods[which]; let id: u64 = if which < 2 { 0 } else { 2 };
    let peer = if which == 1 { "http://b:2" } else if which == 3 { "http://c:3" } else { "" };
    var view = kv_etcd::Membership { .. }; view.source = kv_etcd::Identity { 1, 1, 2, 0 }; view.added = 99;
    var a = kv_etcd::Member { 1, "a", false, .. }; a.peers[0] = "http://a:1"; a.peer_count = 1; view.members.push(a);
    if which >= 2 {
        var b = kv_etcd::Member { 2, "b", which == 2, .. }; b.peers[0] = "http://b:2"; b.peer_count = 1; view.members.push(b);
    }
    var msg = str("\x0a\x06\x08"); msg.push(cluster as u8); msg.append("\x10\x01\x20"); msg.push(term as u8);
    var one = str("\x08\x01\x12\x01a\x1a\x0ahttp://a:1");
    var two = str("\x08\x02\x12\x01b\x1a\x0a"); two.append(if which == 3 { "http://c:3" } else { "http://b:2" });
    if which == 1 { two.append("\x28\x01"); tagged(msg, 18, two); }
    if fault == 1 { one[1] = 0; }
    if fault == 2 { one.append("\x08\x01"); }
    if fault == 3 { one.append("\x28\x02"); }
    if fault == 4 { one[16] = 48; }
    if fault == 5 { one.append("\x1a\x0ahttp://a:1"); }
    if fault == 6 { one.append("\x20\x01"); }
    if fault == 7 { msg[5] = 9; }
    if fault == 8 { msg.append("\x0a\0"); }
    if fault == 9 { one.append("\x12\0"); }
    if fault == 10 { one[7] = 0; }
    if fault == 11 { one.append("\x28\x01"); }
    if fault == 12 && which != 4 { two[1] = 1; }
    if fault == 13 && which != 4 { two[11] = 0; }
    if fault == 14 && which != 4 { two.append("\x28\x01"); }
    let tag: u8 = if which == 1 { 26 } else { 18 };
    tagged(msg, tag, one);
    if which != 4 || fault == 12 || fault == 13 || fault == 14 { tagged(msg, tag, two); }
    if fault == 15 { msg.pop(); }
    let old = view.members.len;
    let ok = kv_etcd::accept_members(method, id, peer, msg, view) == 0;
    let want = cluster == 1 && term >= 2 && (fault == 0 || (which == 0 && (fault == 11 || fault == 14)));
    var safe = view.source.cluster == 1 && view.source.member == 1 && view.members.len >= 1 && view.members[0].id == 1;
    if want {
        safe = safe && view.source.term == (term as u64) && view.added == (if which == 1 { 2 } else { 0 }) && view.members.len == (if which == 4 { 1 } else { 2 });
        if which != 4 { safe = safe && view.members[1].id == 2 && view.members[1].learner == (which == 1 || fault == 14) && view.members[1].peers[0][..] == (if which == 3 { "http://c:3" } else { "http://b:2" }); }
    } else {
        safe = safe && view.source.term == 2 && view.added == 99 && view.members.len == old && !view.members[0].learner && view.members[0].peers[0][..] == "http://a:1";
        if old == 2 { safe = safe && view.members[1].learner == (which == 2) && view.members[1].peers[0][..] == "http://b:2"; }
    }
    law(1938 + i, want, ok, safe);
}

fn snapshot_cases() {
    let sizes = [0, 1, 7, 8, 9, 16, 23, 24];
    let remaining = [0, 1, 7, 8, 9, 15, 16, 17];
    var zeros: u8[4096] = [0; 4096];
    var index = 2418;
    for size in sizes { for left in remaining { for fault in 8 {
        var raw = str("\x10"); raw.push(left as u8);
        tagged(raw, 26, zeros[..size]);
        tagged(raw, 34, if fault == 1 { "3.6" } else { "3.7" });
        if fault == 2 { raw.append("\x10\0"); }
        if fault == 3 { raw.pop(); }
        if fault == 4 { raw.append("\x1a\0"); }
        if fault == 5 { raw.append("\x22\0"); }
        var stage = str(zeros[..4080]);
        var state = kv_etcd::Snapshot { bytes: 4080, chunks: 1, remaining: 16, version: "3.7", sealed: fault == 6, .. };
        let rc = kv_etcd::snapshot_chunk(raw, if fault == 7 { 4095 } else { 4096 }, stage, state);
        let expected = fault == 0 && size > 0 && size + left == 16;
        let n = if expected { 4080 + size } else { 4080 };
        let post = stage.len == n && stage[..] == zeros[..n] && state.bytes == n && state.chunks == (if expected { 2 } else { 1 }) && state.remaining == (if expected { left } else { 16 }) && state.version[..] == "3.7" && state.sealed == (fault == 6);
        law(index, expected, rc == 0, post); index += 1;
    } } }
    let digest = "\xad\x7f\xac\xb2\x58\x6f\xc6\xe9\x66\xc0\x04\xd7\xd1\xd1\x6b\x02\x4f\x58\x05\xff\x7c\xb4\x7c\x7a\x85\xda\xbd\x8b\x48\x89\x2c\xa7";
    for i in 257 {
        var raw = str("\x1a\x20", digest);
        if i < 256 { raw[2 + i / 8] ^= (1 << (i % 8)) as u8; }
        var stage = str(zeros);
        var state = kv_etcd::Snapshot { bytes: 4096, chunks: 1, .. };
        let rc = kv_etcd::snapshot_chunk(raw, 4096, stage, state);
        let expected = i == 256;
        let post = rc == (if expected { 0 } else { 11 }) && stage[..] == zeros[..] && state.bytes == 4096 && state.chunks == 1 && state.sealed == expected && state.hash[..] == (if expected { digest } else { zeros[..32] });
        law(index, expected, rc == 0, post); index += 1;
    }
}
fn lease_cases() {
    var index = 3187;
    for method in ["LeaseGrant", "LeaseKeepAlive", "LeaseTimeToLive", "LeaseRevoke"] {
        for bits in 128 {
            let query = method == "LeaseTimeToLive"; let revoke = method == "LeaseRevoke";
            var raw = str("\x0a\x08\x08\x01\x10\x02\x18\x03\x20\x04");
            if (bits & 1) != 0 { raw[3] = 2; }
            if (bits & 2) != 0 { raw.append("\x10\x09\x10\x09"); }
            if (bits & 4) != 0 { raw.append("\x2a\x01k"); }
            if !revoke {
                raw.push(16); raw.push(if (bits & 8) == 0 { 9 } else { 8 });
                if (bits & 16) == 0 { raw.append("\x18\x04"); }
            }
            if query { raw.append("\x20\x05\x2a\x01k"); }
            if (bits & 32) != 0 { raw.push(26); }
            if (bits & 64) != 0 { raw.append("\x20\x02\x20\x03"); }
            var state = kv_etcd::Lease { source: kv_etcd::Identity { cluster: 1, .. }, id: 77, ttl: 33, .. };
            var keys: kv_etcd::LeaseKey[>..] = []; keys.push(kv_etcd::LeaseKey { 8, 10 });
            let rc = kv_etcd::decode_lease(method, 9, query, raw, state, keys);
            let want = (bits & 103) == 0 && (revoke || (bits & 8) == 0) && (method != "LeaseGrant" || (bits & 16) == 0);
            var post = state.id == 77 && state.ttl == 33 && keys.len == 1 && keys[0].start == 8;
            if want {
                let zero = revoke || (bits & 16) != 0;
                post = state.id == 9 && state.source.member == 2 && state.source.revision == 3 && state.source.term == 4 && state.ttl == (if zero { 0 } else { 4 }) && state.exists == (query || !zero);
                if query { post = post && state.granted == 5 && keys.len == 1 && raw[keys[0].start..keys[0].stop] == "k"; }
                else { post = post && keys.len == 0; }
            }
            law(index, want, rc == 0, post); index += 1;
        }
    }
    for bits in 32 {
        var msg = str("\x0a\x08\x08\x01\x10\x02\x18\x03\x20\x04\x10\x09\x18\xff\xff\xff\xff\xff\xff\xff\xff\xff\x01");
        if (bits & 1) != 0 { msg[13] = 254; }
        if (bits & 2) != 0 { msg.append("\x20\x05"); }
        if (bits & 4) != 0 { msg.append("\x2a\x01k"); }
        if (bits & 8) != 0 { msg.pop(); }
        if (bits & 16) != 0 { msg[11] = 0; }
        var state = kv_etcd::Lease { ttl: 7, exists: true, .. }; var keys: kv_etcd::LeaseKey[>..] = [];
        let rc = kv_etcd::decode_lease("LeaseTimeToLive", 9, true, msg, state, keys);
        let post = if bits == 0 { !state.exists && state.ttl == -1 && state.id == 9 } else { state.exists && state.ttl == 7 && keys.len == 0 };
        law(index, bits == 0, rc == 0, post); index += 1;
    }
    for op in ["LeaseGrant", "LeaseKeepAlive", "LeaseTimeToLive", "LeaseRevoke", "other"] {
        for id in [-1, 0, 1, 127, 128, 9223372036854775807] { for ttl in [-1, 0, 1, 9000000000, 9000000001] { for flag in 2 {
            var dst = str("old");
            let grant = op == "LeaseGrant";
            let want = if grant { id >= 0 && ttl >= 1 && ttl <= 9000000000 && flag == 0 } else { op != "other" && id > 0 && ttl == 0 && (flag == 0 || op == "LeaseTimeToLive") };
            let ok = kv_etcd::lease_request(op, id, ttl, flag == 1, dst);
            let post = if want { dst.len >= 2 && dst[0] == 8 } else { dst[..] == "old" };
            law(index, want, ok, post); index += 1;
        } } }
    }
}
fn renewal_cases() {
    var index = 4031;
    for sent in [999, 1000, 2999, 3000] { for delay in [-1, 0, 1, 999, 1000, 1999, 2000, 3000] { for fault in 10 {
        var item = kv_etcd::Renewal { 9, 3, 1000, 3000, 1, 2, 4 };
        var response = kv_etcd::Lease { source: kv_etcd::Identity { cluster: 1, member: 3, term: 5, .. }, id: 9, ttl: 3, granted: 3, exists: true };
        if fault == 1 { response.source.cluster = 2; }
        if fault == 2 { response.source.member = 0; }
        if fault == 3 { response.source.term = 3; }
        if fault == 4 { response.id = 10; }
        if fault == 5 { response.ttl = 0; }
        if fault == 6 { response.exists = false; }
        if fault == 7 { response.ttl = 1; }
        if fault == 8 { response.ttl = 9000000001; }
        if fault == 9 { response.source.term = 4; }
        let received = sent + delay;
        let rc = kv_etcd::confirm_renewal(1, sent, received, response, item);
        let want = sent >= 1000 && delay >= 0 && received < 3000 && (fault == 0 || fault == 9 || (fault == 7 && delay < 1000));
        var post = item.id == 9 && item.count == 1 && item.member == 2 && item.term == 4 && item.due == 1000 && item.expires == 3000 && item.ttl == 3;
        if want {
            post = item.count == 2 && item.id == 9 && item.member == 3 && item.term == response.source.term && item.ttl == response.ttl;
            post = post && item.due == sent + (if fault == 7 { 333 } else { 1000 }) && item.expires == sent + (if fault == 7 { 1000 } else { 3000 });
        }
        law(index, want, rc == 0, post); index += 1;
    } } }
    for a in 4 { for b in 4 { for c in 4 { for now in [0, 999, 1000, 2999, 3000, 4000] {
        var items: kv_etcd::Renewal[3] = [default<kv_etcd::Renewal>(); 3];
        let times = [a, b, c];
        for i in 3 {
            items[i].id = i + 1;
            if times[i] != 0 { items[i].ttl = 3; items[i].count = 1; items[i].due = 1000 * times[i]; items[i].expires = items[i].due + 2000; }
        }
        let choice = kv_etcd::select_renewal(items, now);
        let expected = if a <= b && a <= c { 0 } else if b <= c { 1 } else { 2 };
        var live = true;
        for t in times { if (t == 1 && now >= 3000) || (t == 2 && now >= 4000) { live = false; } }
        let post = if live { choice == expected } else { choice == -13 };
        law(index, live, choice >= 0, post); index += 1;
    } } } }
    for bits in 16 {
        var group = [kv_etcd::Renewal { id: 1, .. }, kv_etcd::Renewal { id: 2, .. }];
        if (bits & 1) != 0 { group[1].id = 1; }
        if (bits & 2) != 0 { group[0].id = 0; }
        if (bits & 4) != 0 { group[0].due = 1; }
        if (bits & 8) != 0 { group[1].count = -1; }
        let result = kv_etcd::select_renewal(group, 0);
        law(index, bits == 0, result >= 0, result == (if bits == 0 { 0 } else { -1 })); index += 1;
    }
}

fn secure_cases() {
    var index = 4751;
    for rev in 5 { for term in 4 { for mask in 32 {
        var reply = str("\x0a\x08\x08\x09\x10\x07\x18\0\x20\0");
        reply[7] = rev as u8; reply[9] = term as u8;
        if (mask & 1) != 0 { reply[3] = 8; }
        if (mask & 2) != 0 { reply[5] = 0; }
        if (mask & 4) != 0 { reply[0] = 18; }
        if (mask & 8) != 0 { reply.append("\x0a\0"); }
        if (mask & 16) != 0 { reply.pop(); }
        var prior = kv_etcd::Identity { 9, 3, 2, 2 };
        let valid = rev > 2 && term >= 2 && mask == 0;
        let rc = kv_etcd::accept_write(reply, prior);
        let post = if valid { prior.member == 7 && prior.term == term as u64 && prior.revision == rev } else { prior.member == 3 && prior.term == 2 && prior.revision == 2 };
        law(index, valid, rc == 0, prior.cluster == 9 && post); index += 1;
    } } }
    let hosts = ["localhost", "127.0.0.1", "", "a/b", "a\0b"];
    let ports: i32[4] = [0, 1, 65535, 65536];
    for h in hosts.len { for p in 4 { for n in [0, 16379, 16380] {
        var input = str(""); for j in n { input.push(97); }
        var out = str("prior");
        let valid = h < 2 && (p == 1 || p == 2) && n <= 16379;
        let ok = kv_etcd::secure_packet(hosts[h], ports[p], "/etcdserverpb.KV/Put", input, out);
        var post = out[..] == "prior";
        if ok && out.len > 55 + n {
            let end = out.len - n;
            post = out[..5] == "prior" && out[53..55] == "\x83\x87" && out[end..] == input[..] && out[end - 5] == 0 && out[end - 4] == 0 && out[end - 3] == 0 && (out[end - 2] as i64) * 256 + out[end - 1] == n;
        }
        law(index, valid, ok, post); index += 1;
    } } }
}
fn stream_cases() {
    var index = 5451;
    // A single WatchResponse containing a PUT followed by a DELETE.
    for a in 5 { for b in 6 { for fault in 12 {
        var msg = str("\x0a\x08\x08\x09\x10\x07\x18\x04\x20\x02\x10\x01");
        msg.append("\x5a\x0a\x12\x08\x0a\x01k\x18"); msg.push(a as u8); msg.append("\x2a\x01v");
        msg.append("\x5a\x09\x08\x01\x12\x05\x0a\x01k\x18"); msg.push(b as u8);
        if fault == 1 { msg[3] = 8; }
        if fault == 2 { msg[11] = 2; }
        if fault == 3 { msg[32] = 120; }
        if fault == 4 { msg.pop(); }
        if fault == 5 { msg.append("\x38\x01"); }
        if fault == 6 { msg.append("\x18\x01"); }
        if fault == 7 { msg.append("\x20\x01\x28\x03"); }
        if fault == 8 { msg[5] = 0; }
        if fault == 9 { msg[9] = 0; }
        if fault == 10 { msg.append("\x10\x01"); }
        var stream = kv_etcd::SecureStream { .. };
        stream.cluster = 9; stream.floor = 2;
        stream.w = kv_etcd::Watch { fd: 1, key: "k", created: fault != 11, .. };
        stream.pending.append("\0\0\0\0"); stream.pending.push(msg.len as u8); stream.pending.append(msg);
        var cursor = kv_etcd::Cursor { 0, false }; var value = str("prior");
        let ok = kv_etcd::secure_next(stream, 1000, cursor, value) == 0;
        let expected = fault == 0 && a >= 2 && a < b && b <= 4;
        var post = cursor.revision == 0 && !cursor.exists && value[..] == "prior" && stream.w.fd == 0 && stream.changes.len == 0 && stream.pending.len == 0 && stream.batch.len == 0;
        if ok {
            post = cursor.revision == a && cursor.exists && value[..] == "v" && stream.changes.len == 2 && stream.pos == 1;
            if post {
                post = kv_etcd::secure_next(stream, 1000, cursor, value) == 0 && cursor.revision == b && !cursor.exists && value.len == 0 && stream.changes.len == 0 && stream.batch.len == 0;
            }
        }
        law(index, expected, ok, post); index += 1;
    } } }
    for rev in 5 { for term in 4 { for mask in 16 {
        var msg = str("\x0a\x08\x08\x09\x10\x07\x18\0\x20\0\x10\x01\x1a\x06\x12\x04\x0a\x02\x18\0");
        msg[7] = rev as u8; msg[9] = term as u8; msg[19] = rev as u8;
        if (mask & 1) != 0 { msg[3] = 8; }
        if (mask & 2) != 0 { msg[5] = 0; }
        if (mask & 4) != 0 { msg[19] = 1; }
        if (mask & 8) != 0 { msg[14] = 26; }
        var id = kv_etcd::Identity { 9, 3, 2, 2 };
        let ok = kv_etcd::accept_compare("k", 1, false, msg, id) == 0;
        let expected = rev > 2 && term >= 2 && mask == 0;
        let post = if expected { id.member == 7 && id.term == term as u64 && id.revision == rev } else { id.member == 3 && id.term == 2 && id.revision == 2 };
        law(index, expected, ok, id.cluster == 9 && post); index += 1;
    } } }
    for ttl in 4 { for mask in 16 {
        var msg = str("\x0a\x08\x08\x09\x10\x07\x18\x03\x20\x02\x10\x06\x18"); msg.push(ttl as u8);
        if (mask & 1) != 0 { msg[3] = 8; }
        if (mask & 2) != 0 { msg[11] = 5; }
        if (mask & 4) != 0 { msg[5] = 0; }
        if (mask & 8) != 0 { msg.append("\x18\x01"); }
        var lease = kv_etcd::Lease { source: kv_etcd::Identity { cluster: 9, .. }, id: 6, ttl: 7, exists: true, .. };
        var rows: kv_etcd::LeaseKey[>..] = [];
        let ok = kv_etcd::decode_lease("LeaseKeepAlive", 6, false, msg, lease, rows) == 0;
        let post = if mask == 0 { lease.ttl == ttl && lease.exists == (ttl > 0) && lease.source.member == 7 } else { lease.ttl == 7 && lease.exists && lease.source.member == 0 };
        law(index, mask == 0, ok, lease.id == 6 && lease.source.cluster == 9 && rows.len == 0 && post); index += 1;
    } }
}
fn add_reply(packet: u8[>..]&, msg: const u8[:]) {
    packet.append("\0\0\0\0"); packet.push(msg.len as u8); packet.append(msg);
}
fn prefix_cases() {
    var index = 6195;
    for a in 6 { for b in 6 { for fault in 14 {
        let header = "\x0a\x08\x08\x09\x10\x07\x18\x04\x20\x02\x10\x01";
        var first = str(header); var last = str(header);
        first.append("\x38\x01\x5a\x0b\x12\x09\x0a\x02pa\x18"); first.push(a as u8); first.append("\x2a\x01x");
        last.append("\x5a\x0b\x12\x09\x0a\x02pb\x18"); last.push(b as u8); last.append("\x2a\x01y");
        if fault == 1 { last[3] = 8; }
        if fault == 2 { last[5] = 6; }
        if fault == 3 { last[7] = 5; }
        if fault == 4 { last[9] = 3; }
        if fault == 5 { last[11] = 2; }
        if fault == 6 { last[18] = 113; }
        if fault == 7 { last.pop(); }
        if fault == 8 { last.append("\x20\x01\x28\x04"); }
        if fault == 9 { last.append("\x18\x01"); }
        if fault == 10 { last.append("\x38\x02"); }
        if fault == 11 { last.clear(); last.append(header); }
        if fault == 12 { first[20] = 111; }
        if fault == 13 { last.append("\x10\x01"); }
        var stream = kv_etcd::SecureStream { .. };
        stream.w = kv_etcd::Watch { fd: 1, key: "p", created: true, .. };
        stream.prefix = true; stream.cluster = 9; stream.floor = 2;
        add_reply(stream.pending, first); add_reply(stream.pending, last);
        var batch = kv_etcd::PrefixBatch { .. }; batch.raw.append("prior"); batch.fragments = 7;
        var rev = 1;
        let ok = kv_etcd::secure_prefix_next(stream, 1000, rev, batch) == 0;
        let expected = fault == 0 && 2 <= a && a <= b && b <= 4;
        var post = rev == 1 && batch.raw[..] == "prior" && batch.rows.len == 0 && batch.fragments == 7 && stream.w.fd == 0;
        if ok && batch.rows.len == 2 {
            let x = batch.rows[0]; let y = batch.rows[1];
            post = batch.fragments == 2 && rev == b && x.revision == a && y.revision == b && batch.source.cluster == 9 && batch.raw[x.key..x.stop] == "pa" && batch.raw[y.key..y.stop] == "pb" && batch.raw[x.start..x.end] == "x" && batch.raw[y.start..y.end] == "y";
        }
        law(index, expected, ok, post); index += 1;
    } } }
    for header in 6 { for modified in 6 { for fault in 8 {
        var page = str("\x0a\x08\x08\x09\x10\x07\x18\0\x20\x02\x12\x06\x0a\x02pb\x18\0\x20\x01");
        page[7] = header as u8; page[17] = modified as u8;
        if fault == 1 { page[3] = 8; }
        if fault == 2 { page[14] = 113; }
        if fault == 3 { page[15] = 97; }
        if fault == 4 { page[19] = 2; }
        if fault == 5 { page.append("\x18\x01"); }
        if fault == 6 { page.pop(); }
        if fault == 7 { page[5] = 0; }
        var cursor = kv_etcd::ListCursor { 9, "p", 3, 1, "pa\0", false };
        var rows: kv_etcd::Entry[>..] = []; rows.push(kv_etcd::Entry { modified: 42, .. });
        let ok = kv_etcd::accept_list(cursor, 1, page, rows) == 0;
        let expected = header >= 3 && modified >= 1 && modified <= 3 && fault == 0;
        let state = if expected { cursor.done && cursor.remaining == 0 && cursor.next_key.len == 0 && rows[0].modified == modified } else { !cursor.done && cursor.remaining == 1 && cursor.next_key[..] == "pa\0" && rows[0].modified == 42 };
        law(index, expected, ok, state && rows.len == 1 && cursor.revision == 3); index += 1;
    } } }
    for rev in 5 { for mask in 32 {
        var raw = str("\x0a\x08\x08\x09\x10\x07\x18\0\x20\x02\x10\x01\x1a\x06\x12\x04\x0a\x02\x18\0\x1a\x06\x12\x04\x0a\x02\x18\0");
        raw[7] = rev as u8; raw[19] = rev as u8; raw[27] = rev as u8;
        if (mask & 1) != 0 { raw[3] = 8; }
        if (mask & 2) != 0 { raw[27] = 1; }
        if (mask & 4) != 0 { raw[22] = 26; }
        if (mask & 8) != 0 { raw[9] = 1; }
        if (mask & 16) != 0 { raw.pop(); }
        var prior = kv_etcd::Identity { 9, 3, 2, 2 };
        let ok = kv_etcd::accept_pair(raw, 1, prior) == 0;
        let expected = mask == 0 && rev > 2;
        let post = if expected { prior.revision == rev && prior.member == 7 } else { prior.revision == 2 && prior.member == 3 };
        law(index, expected, ok, post && prior.cluster == 9 && prior.term == 2); index += 1;
    } }
    let starts = ["", "a", "a\xff", "a\xff\xff", "\xff", "\xff\xff", "\0", "p/"];
    let ends = ["old", "b", "b", "b", "\0", "\0", "\x01", "p0"];
    for i in starts.len {
        var end = str("old"); let ok = kv_etcd::prefix_end(starts[i], end);
        law(index, i != 0, ok, end[..] == ends[i]); index += 1;
    }
    member_name_model(index);
}
fn member_name_model(start: i64) {
    let labels = ["node", "node-2.lab", "", "node/2", "-node", "node..lab", "bad.", "UPPER"];
    let old = ["s-12345678", "node-2.lab-01234abc", "n-0123456g", ""];
    let ids = ["ABCDEF12-1111-4444-8888-0123456789ab", "", "abcdef12-1111-1444-8888-0123456789ab", "abcdef12-1111-4444-7888-0123456789ab"];
    var row = start;
    for label in 8 { for saved in 4 { for source in 4 { for mask in 4 {
        let reuse = mask == 1;
        var name = str("untouched");
        let rc = kv_etcd::choose_member(labels[label], old[saved], mask % 2 == 1, mask >= 2, ids[source], name);
        let want = if reuse { saved < 2 } else { label < 2 && source == 0 };
        let code = if want { 0 } else if !reuse && label < 2 { 17 } else { 14 };
        let expected = if !want { str("untouched") } else if reuse { str(old[saved]) } else { str(labels[label], "-abcdef12") };
        law(row, want, rc == 0, name[..] == expected[..] && rc == code);
        row += 1;
    } } } }
}
