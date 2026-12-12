namespace crypto_tls;

import std;
import net;
import .crypto_x509;
import .crypto_ecdsa;
import os;

// SHA-512 constants use the fractional roots of consecutive primes.
let K512: u64[80] = [
    0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc,
    0x3956c25bf348b538, 0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118,
    0xd807aa98a3030242, 0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
    0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235, 0xc19bf174cf692694,
    0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0xfc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
    0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
    0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4,
    0xc6e00bf33da88fc2, 0xd5a79147930aa725, 0x6ca6351e003826f, 0x142929670a0e6e70,
    0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
    0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
    0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30,
    0xd192e819d6ef5218, 0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
    0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8,
    0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3,
    0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
    0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b,
    0xca273eceea26619c, 0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178,
    0x6f067aa72176fba, 0xa637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
    0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c,
    0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817];
fn sha512(data: const u8[:]) -> u8[64] {
    var h: u64[8] = [0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
       0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179];
    var msg = str(data); msg.push(128); while msg.len % 128 != 120 { msg.push(0); }
    for j in 8 { msg.push(((data.len * 8) >> (8 * (7 - j))) as! u8); }
    for chunk in msg.len / 128 {
        var w: u64[80] = [0; 80]; for i in 128 { w[i / 8] = (w[i / 8] << 8) | msg[chunk * 128 + i]; }
        for i in 16..80 { let x = w[i - 15]; let y = w[i - 2];
            w[i] = w[i - 16] + (rotr(x, 1) ^ rotr(x, 8) ^ (x >> 7)) + w[i - 7] + (rotr(y, 19) ^ rotr(y, 61) ^ (y >> 6)); }
        var v = h;
        for i in 80 {
            let e = v[4]; let a = v[0];
            let t = v[7] + (rotr(e, 14) ^ rotr(e, 18) ^ rotr(e, 41)) + ((e & v[5]) ^ ((~e) & v[6])) + K512[i] + w[i];
            let u = (rotr(a, 28) ^ rotr(a, 34) ^ rotr(a, 39)) + ((a & v[1]) ^ (a & v[2]) ^ (v[1] & v[2]));
            for j in 7 { v[7 - j] = v[6 - j]; } v[4] += t; v[0] = t + u; }
        for i in 8 { h[i] += v[i]; } }
    var out: u8[64] = [0; 64]; for i in 64 { out[i] = (h[i / 8] >> (8 * (7 - i % 8))) as! u8; } return out;
}

// Edwards25519 in extended coordinates, radix 2^15.
struct Field { a: i64[17] = [0; 17] }
struct Point { x: Field, y: Field, z: Field, t: Field }
let ZERO = Field { .. };
let ONE = Field { [1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0] };
let D = Field { [30883, 9906, 14120, 12122, 2743, 10299, 4944, 14341, 6144, 29649, 26077, 14851, 14540, 32718, 2779, 13943, 20995] };
let SQRT_M1 = Field { [8368, 5149, 27805, 10096, 18316, 9724, 427, 8588, 10031, 30639, 25847, 26628, 12980, 15329, 5104, 4672, 11139] };
let ORDER: u8[32] = [237, 211, 245, 92, 26, 99, 18, 88, 214, 156, 247, 162, 222, 249, 222, 20, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 16];
let BASE:  u8[32] = [88, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102, 102];
fn reduce_field(v: Field) -> Field {
    var b = v;
    for pass in 3 {
        for i in 16 { b.a[i + 1] += b.a[i] >> 15; b.a[i] &= 32767; }
        b.a[0] += 19 * (b.a[16] >> 15); b.a[16] &= 32767; }
    var high = b.a[0] >= 32749; for j in 1..17 { if b.a[j] != 32767 { high = false; } }
    if high { let n = b.a[0] - 32749; b = ZERO; b.a[0] = n; }
    return b;
}
fn plus(a: Field, b: Field) -> Field { var r = ZERO; for i in 17 { r.a[i] = a.a[i] + b.a[i]; } return reduce_field(r); }
fn sub(a: Field, b: Field) -> Field { var r = ZERO; for i in 17 { r.a[i] = a.a[i] + 65534 - b.a[i]; } r.a[0] -= 36; return reduce_field(r); }
fn mul(a: Field, b: Field) -> Field {
    var r = ZERO; for i in 17 { for j in 17 { let k = i + j;
        if k >= 17 { r.a[k - 17] += 19 * a.a[i] * b.a[j]; } else { r.a[k] += a.a[i] * b.a[j]; } } }
    return reduce_field(r);
}
fn equal(a: Field, b: Field) -> bool { for i in 17 { if a.a[i] != b.a[i] { return false; } } return true; }
fn power(x: Field, exponent: const u8[:]) -> Field {
    var r = ONE; for i in 255 { let k = 254 - i; r = mul(r, r);
        if ((exponent[k / 8] >> (k % 8)) & 1) != 0 { r = mul(r, x); } } return r;
}
fn identity() -> Point { return Point { ZERO, ONE, ONE, ZERO }; }
fn unpack(s: const u8[:]) -> Point, bool {
    if s.len != 32 { return identity(), false; }
    var y = ZERO; for j in 255 { y.a[j / 15] |= (((s[j / 8] as i64) >> (j % 8)) & 1) << (j % 15); }
    if !equal(y, reduce_field(y)) { return identity(), false; }
    let inv: u8[32] = [235, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 127]; let root: u8[32] = [254, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 15];
    let yy = mul(y, y); let xx = mul(sub(yy, ONE), power(plus(mul(D, yy), ONE), inv));
    var x = power(xx, root); if !equal(mul(x, x), xx) { x = mul(x, SQRT_M1); }
    let sign = s[31] >> 7;
    if !equal(mul(x, x), xx) || (sign == 1 && equal(x, ZERO)) { return identity(), false; }
    if (x.a[0] & 1) != sign { x = sub(ZERO, x); }
    return Point { x, y, ONE, mul(x, y) }, true;
}
fn add_point(p: Point, q: Point) -> Point {
    let a = mul(sub(p.y, p.x), sub(q.y, q.x)); let b = mul(plus(p.y, p.x), plus(q.y, q.x));
    let c = mul(plus(D, D), mul(p.t, q.t)); let z = mul(p.z, q.z); let d = plus(z, z);
    let e = sub(b, a); let f = sub(d, c); let g = plus(d, c); let h = plus(b, a);
    return Point { mul(e, f), mul(g, h), mul(f, g), mul(e, h) };
}
fn scale(p: Point, s: const u8[:]) -> Point {
    var r = identity();
    for j in s.len * 8 { let i = s.len * 8 - 1 - j; r = add_point(r, r);
        if ((s[i / 8] >> (i % 8)) & 1) != 0 { r = add_point(r, p); } } return r;
}
fn same(p: Point, q: Point) -> bool {
    return equal(mul(p.x, q.z), mul(p.z, q.x)) && equal(mul(p.y, q.z), mul(p.z, q.y));
}
fn canonical(s: const u8[:]) -> bool {
    for j in 32 { let k = 31 - j; if s[k] != ORDER[k] { return s[k] < ORDER[k]; } } return false;
}
fn verify_signature(key: const u8[:], msg: const u8[:], sig: const u8[:]) -> bool {
    if sig.len != 64 || key.len != 32 || !canonical(sig[32..]) { return false; }
    let a, valid = unpack(key); if !valid || same(a, identity()) || !same(scale(a, ORDER), identity()) { return false; }
    let r, ok = unpack(sig[..32]); if !ok { return false; }
    let base, good = unpack(BASE); if !good { return false; }
    var input = str(sig[..32]); input.append(key); input.append(msg);
    let h = sha512(input);
    return same(scale(base, sig[32..]), add_point(r, scale(a, h)));
}

// Restricted DER decoder. Each child must fit entirely inside its parent.
struct Span { pos: i64 = 0, first: i64 = 0, end: i64 = 0 }
fn tlv(s: const u8[:], parent: Span&, tag: u8, out: Span&) -> bool {
    let i = parent.pos; if i < 0 || parent.end > s.len || i + 2 > parent.end || s[i] != tag { return false; }
    var n = s[i + 1] as i64; var start = i + 2;
    if n >= 128 {
        let count = n - 128; if count == 0 || count > 3 || start + count > parent.end || s[start] == 0 { return false; }
        n = 0; for j in count { n = n * 256 + s[start + j]; } if n < 128 { return false; } start += count; }
    if start + n > parent.end { return false; }
    out = Span { start, start, start + n }; parent.pos = start + n; return true;
}
fn algorithm(s: const u8[:], parent: Span&) -> bool {
    var a = Span { .. }; let oid: u8[5] = [6, 3, 43, 101, 112];
    return tlv(s, parent, 48, a) && s[a.first..a.end] == oid[..];
}
fn utc(s: const u8[:], v: Span&) -> i64 {
    var t = Span { .. }; if !tlv(s, v, 23, t) || t.end - t.first != 13 || s[t.end - 1] != 'Z' { return -1; }
    let digits = s[t.first..t.end - 1]; var x = 0;
    for c in digits { if c < '0' || c > '9' { return -1; } x = x * 10 + c - 48; }
    return x + (if x < 500000000000 { 20000000000000 } else { 19000000000000 });
}
fn san(s: const u8[:], t: Span&, host: const u8[:]) -> bool {
    var ext = Span { .. }; var list = Span { .. }; var item = Span { .. }; var oid = Span { .. }; var value = Span { .. }; var names = Span { .. }; var dns = Span { .. };
    let san_id: u8[3] = [85, 29, 17];
    if !tlv(s, t, 163, ext) || !tlv(s, ext, 48, list) || !tlv(s, list, 48, item) || !tlv(s, item, 6, oid) || s[oid.first..oid.end] != san_id[..] { return false; }
    if !tlv(s, item, 4, value) || !tlv(s, value, 48, names) || !tlv(s, names, 130, dns) { return false; }
    if t.pos != t.end || ext.pos != ext.end || list.pos != list.end || item.pos != item.end || value.pos != value.end || names.pos != names.end { return false; }
    return s[dns.first..dns.end] == host;
}
fn validate_chain(s: const u8[:], root_key: const u8[:], host: const u8[:], now: i64, out: u8[:]) -> bool {
    if out.len != 32 || host.len == 0 || host.len > 253 { return false; }
    for c in host { if !((c >= 97 && c <= 122) || (c >= 48 && c <= 57) || c == 45 || c == 46) { return false; } }
    var doc = Span { 0, 0, s.len }; var outer = Span { .. }; var t = Span { .. }; var sig = Span { .. };
    if !tlv(s, doc, 48, outer) || doc.pos != doc.end { return false; }
    let start = outer.pos;
    if !tlv(s, outer, 48, t) || !algorithm(s, outer) || !tlv(s, outer, 3, sig) || outer.pos != outer.end || sig.end - sig.first != 65 || s[sig.first] != 0 { return false; }
    var version = Span { .. }; var serial = Span { .. }; var issuer = Span { .. }; var validity = Span { .. }; var subject = Span { .. }; var spki = Span { .. }; var key = Span { .. };
    let v3: u8[3] = [2, 1, 2];
    if !tlv(s, t, 160, version) || s[version.first..version.end] != v3[..] || !tlv(s, t, 2, serial) || serial.end == serial.first || !algorithm(s, t) { return false; }
    if !tlv(s, t, 48, issuer) || !tlv(s, t, 48, validity) || !tlv(s, t, 48, subject) || !tlv(s, t, 48, spki) { return false; }
    let before = utc(s, validity); let after = utc(s, validity);
    if before < 0 || validity.pos != validity.end || now < before || now > after { return false; }
    if !algorithm(s, spki) || !tlv(s, spki, 3, key) || key.end - key.first != 33 || s[key.first] != 0 || spki.pos != spki.end { return false; }
    if !san(s, t, host) || !verify_signature(root_key, s[start..t.end], s[sig.first + 1..sig.end]) { return false; }
    for i in 32 { out[i] = s[key.first + 1 + i]; } return true;
}

let SHA256_K: u32[64] = [
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

struct Sha256 {
    h: u32[8] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ],
    buf:         u8[64] = [0; 64],
    buf_len:     i64    = 0,
    total_bytes: u64    = 0,
}

fn sha256_init() -> Sha256 {
    return Sha256 { .. };
}

fn sha256_block(st: Sha256&, blk: const u8[:]) {
    var w: u32[64] = [0; 64];
    for i in 16 {
        let j = i * 4;
        w[i] = ((blk[j] as u32) << 24) | ((blk[j + 1] as u32) << 16) |
               ((blk[j + 2] as u32) << 8) | blk[j + 3];
    }
    for i in 16..64 {
        let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
        let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    var a = st.h[0];
    var b = st.h[1];
    var c = st.h[2];
    var d = st.h[3];
    var e = st.h[4];
    var f = st.h[5];
    var g = st.h[6];
    var h = st.h[7];
    for i in 64 {
        let S1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
        let ch = (e & f) ^ ((~e) & g);
        let temp1 = h + S1 + ch + SHA256_K[i] + w[i];
        let S0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
        let maj = (a & b) ^ (a & c) ^ (b & c);
        let temp2 = S0 + maj;
        h = g;
        g = f;
        f = e;
        e = d + temp1;
        d = c;
        c = b;
        b = a;
        a = temp1 + temp2;
    }
    st.h[0] = st.h[0] + a;
    st.h[1] = st.h[1] + b;
    st.h[2] = st.h[2] + c;
    st.h[3] = st.h[3] + d;
    st.h[4] = st.h[4] + e;
    st.h[5] = st.h[5] + f;
    st.h[6] = st.h[6] + g;
    st.h[7] = st.h[7] + h;
}

fn sha256_update(st: Sha256&, data: const u8[:]) {
    var pos: i64 = 0;
    st.total_bytes = st.total_bytes + (data.len as u64);
    if st.buf_len > 0 {
        let need = 64 - st.buf_len;
        let take = if data.len < need { data.len } else { need };
        for i in take { st.buf[st.buf_len + i] = data[i]; }
        st.buf_len += take;
        pos += take;
        if st.buf_len == 64 {
            sha256_block(st, st.buf[..]);
            st.buf_len = 0;
        }
    }
    while pos + 64 <= data.len {
        sha256_block(st, data[pos..pos + 64]);
        pos += 64;
    }
    while pos < data.len {
        st.buf[st.buf_len] = data[pos];
        st.buf_len += 1;
        pos += 1;
    }
}

fn sha256_final(st: Sha256&) -> u8[32] {
    let bits = st.total_bytes * 8;
    st.buf[st.buf_len] = 0x80;
    st.buf_len += 1;
    if st.buf_len > 56 {
        while st.buf_len < 64 {
            st.buf[st.buf_len] = 0;
            st.buf_len += 1;
        }
        sha256_block(st, st.buf[..]);
        st.buf_len = 0;
    }
    while st.buf_len < 56 {
        st.buf[st.buf_len] = 0;
        st.buf_len += 1;
    }
    for i in 8 {
        let shift = (7 - i) * 8;
        st.buf[56 + i] = ((bits >> (shift as u64)) & 0xFF) as! u8;
    }
    sha256_block(st, st.buf[..]);
    var out: u8[32] = [0; 32];
    for i in 8 {
        let v = st.h[i];
        out[i * 4] = ((v >> 24) & 0xFF) as! u8;
        out[i * 4 + 1] = ((v >> 16) & 0xFF) as! u8;
        out[i * 4 + 2] = ((v >> 8) & 0xFF) as! u8;
        out[i * 4 + 3] = (v & 0xFF) as! u8;
    }
    return out;
}

fn sha256(data: const u8[:]) -> u8[32] {
    var st = sha256_init();
    sha256_update(st, data);
    return sha256_final(st);
}

fn hex_encode(data: const u8[:], out: u8[>..]&) {
    let digits = "0123456789abcdef";
    for b in data {
        out.push(digits[(b >> 4) as i64]);
        out.push(digits[(b & 15) as i64]);
    }
}

fn sha256_hex(data: const u8[:]) -> u8[>..] {
    let digest = sha256(data);
    var out: u8[>..] = [];
    hex_encode(digest[..], out);
    return out;
}

// RFC 8439. All words, counters and lengths are little endian.
fn load32(s: const u8[:], i: i64) -> u32 {
    var x: u32 = 0; for j in 4 { x |= (s[i + j] as u32) << (8 * j); } return x;
}
fn quarter(x: u32[:], a: i64, b: i64, c: i64, d: i64) {
    x[a] += x[b]; x[d] = rotl(x[d] ^ x[a], 16); x[c] += x[d]; x[b] = rotl(x[b] ^ x[c], 12);
    x[a] += x[b]; x[d] = rotl(x[d] ^ x[a], 8); x[c] += x[d]; x[b] = rotl(x[b] ^ x[c], 7);
}
fn stream(key: const u8[:], nonce: const u8[:], counter: u32) -> u8[64] {
    var init: u32[16] = [0; 16];
    for j in 4 { init[j] = load32("expand 32-byte k", 4 * j); }
    for j in 8 { init[4 + j] = load32(key, 4 * j); } init[12] = counter;
    for j in 3 { init[j + 13] = load32(nonce, 4 * j); }
    var x = init;
    for r in 10 {
        for i in 4 { quarter(x, i, i + 4, i + 8, i + 12); }
        for i in 4 { quarter(x, i, 4 + (i + 1) % 4, 8 + (i + 2) % 4, 12 + (i + 3) % 4); }
    }
    var out: u8[64] = [0; 64];
    for i in 16 { let word = x[i] + init[i]; for j in 4 { out[4 * i + j] = (word >> (8 * j)) as! u8; } }
    return out;
}
fn xor_text(key: const u8[:], nonce: const u8[:], s: const u8[:], out: u8[>..]&) {
    for j in (s.len + 63) / 64 { let mask = stream(key, nonce, (j + 1) as u32);
        for k in min(64, s.len - 64 * j) { out.push(s[64 * j + k] ^ mask[k]); } }
}
// Thirteen radix-1024 limbs. Reduce the high terms with 2^130 = 5 mod p.
fn limbs(bytes: const u8[:]) -> i64[13] {
    var a: i64[13] = [0; 13];
    for j in 128 { a[j / 10] |= (((bytes[j / 8] as i64) >> (j % 8)) & 1) << (j % 10); }
    return a;
}
fn normalize(a: i64[:]) {
    for pass in 3 { for j in 12 { a[j + 1] += a[j] / 1024; a[j] %= 1024; }
        a[0] += 5 * (a[12] / 1024); a[12] %= 1024; }
}
fn absorb(h: i64[:], r: const i64[:], s: const u8[:]) {
    for chunk in (s.len + 15) / 16 {
        var b: u8[16] = [0; 16]; for j in min(16, s.len - chunk * 16) { b[j] = s[chunk * 16 + j]; }
        let m = limbs(b); for j in 13 { h[j] += m[j]; } h[12] += 256;
        var v: i64[13] = [0; 13];
        for i in 13 { for j in 13 { let k = i + j; v[k % 13] += h[i] * r[j] * (if k >= 13 { 5 } else { 1 }); } }
        normalize(v); for i in 13 { h[i] = v[i]; }
    }
}
fn mac(key: const u8[:], nonce: const u8[:], aad: const u8[:], ct: const u8[:]) -> u8[16] {
    var one = stream(key, nonce, 0); for i in 4 { one[4 * i + 3] &= 15; } for i in 1..4 { one[4 * i] &= 252; }
    let r = limbs(one); var h: i64[13] = [0; 13]; absorb(h, r, aad); absorb(h, r, ct);
    var lengths: u8[16] = [0; 16]; for i in 8 { lengths[i] = (aad.len >> (8 * i)) as! u8; lengths[i + 8] = (ct.len >> (8 * i)) as! u8; }
    absorb(h, r, lengths);
    var plus = h; plus[0] += 5; for j in 12 { plus[j + 1] += plus[j] / 1024; plus[j] %= 1024; }
    if plus[12] >= 1024 { h = plus; }
    var out: u8[16] = [0; 16]; var carry = 0;
    for i in 16 { var v = carry + one[16 + i]; for j in 8 { let k = 8 * i + j; v += ((h[k / 10] >> (k % 10)) & 1) << j; }
        out[i] = v as! u8; carry = v / 256; }
    return out;
}
fn aead_diagnostic(k: const u8[:], n: const u8[:], len: i64) -> const u8[:] {
    if k.len != 32 || n.len != 12 || len < 0 || len > 274877906880 { return "invalid length"; } return "";
}
fn seal_message(k: const u8[:], n: const u8[:], aad: const u8[:], msg: const u8[:], out: u8[>..]&) -> bool {
    if aead_diagnostic(k, n, msg.len).len > 0 { return false; }
    var ct: u8[>..] = []; xor_text(k, n, msg, ct); let tag = mac(k, n, aad, ct); out.append(ct); out.append(tag); return true;
}
fn open_message(k: const u8[:], n: const u8[:], aad: const u8[:], msg: const u8[:], out: u8[>..]&) -> bool {
    let size = msg.len - 16; if aead_diagnostic(k, n, size).len > 0 { return false; }
    let tag = mac(k, n, aad, msg[..size]); var diff: u8 = 0; for i in 16 { diff |= tag[i] ^ msg[size + i]; }
    if diff != 0 { return false; }
    xor_text(k, n, msg[..size], out); return true;
}

// Post-ServerHello client. The caller supplies the exact Hello transcript and
// the negotiated X25519 secret. Only TLS_CHACHA20_POLY1305_SHA256 is supported.
fn auth(k: const u8[:], s: const u8[:]) -> u8[32] {
    var inner: u8[64] = [54; 64]; var outer: u8[64] = [92; 64];
    for i in min(64, k.len) { inner[i] ^= k[i]; outer[i] ^= k[i]; }
    var first = sha256_init(); sha256_update(first, inner); sha256_update(first, s);
    let mid = sha256_final(first); var second = sha256_init(); sha256_update(second, outer); sha256_update(second, mid); return sha256_final(second);
}
fn derive(k: const u8[:], name: const u8[:], ctx: const u8[:], n: i64) -> u8[32] {
    var info: u8[>..] = []; info.push(0); info.push(n as u8); info.push((6 + name.len) as u8); info.append("tls13 "); info.append(name);
    info.push(ctx.len as u8); info.append(ctx); info.push(1); return auth(k, info);
}
fn big(s: const u8[:], at: i64, n: i64) -> i64 {
    if at < 0 || at + n > s.len { return -1; } var x = 0; for j in n { x = x * 256 + s[at + j]; } return x;
}
struct Session { key: u8[32] = [0; 32], iv: u8[12] = [0; 12], seq: u64 = 0, live: bool = false }
fn close(c: Session&) { c = Session { .. }; }
fn install(c: Session&, secret: const u8[:]) {
    c.key = derive(secret, "key", "", 32); let iv = derive(secret, "iv", "", 12);
    for i in 12 { c.iv[i] = iv[i]; } c.seq = 0; c.live = true;
}
fn decrypt(c: Session&, wire: const u8[:], kind: u8, out: u8[>..]&) -> bool {
    if !c.live || wire.len < 22 || wire.len > 16645 || big(wire, 0, 3) != 0x170303 || big(wire, 3, 2) != wire.len - 5 || c.seq == 0xffffffffffffffff { return false; }
    var nonce = c.iv; for j in 8 { nonce[11 - j] ^= (c.seq >> (8 * j)) as! u8; }
    var clear: u8[>..] = []; if !open_message(c.key, nonce, wire[..5], wire[5..], clear) { return false; }
    var n = clear.len; while n > 0 && clear[n - 1] == 0 { n -= 1; }
    if n == 0 || clear[n - 1] != kind || n > 16385 { return false; }
    out.append(clear[..n - 1]); c.seq += 1; return true;
}
fn read(c: Session&, wire: const u8[:], out: u8[>..]&) -> bool {
    if !decrypt(c, wire, 23, out) { close(c); return false; } return true;
}
fn connect(c: Session&, hello: const u8[:], shared: const u8[:], record: const u8[:], host: const u8[:], trust: const u8[:], now: i64) -> bool {
    close(c); let zeros: u8[32] = [0; 32];
    if hello.len < 8 || shared.len != 32 || shared == zeros[..] || hello[0] != 1 { return false; }
    let off = 4 + big(hello, 1, 3);
    if off + 42 > hello.len || hello[off] != 2 || off + 4 + big(hello, off + 1, 3) != hello.len || hello[off + 38] != 0 || big(hello, off + 39, 2) != 0x1303 { return false; }
    let early = auth(zeros, zeros); let empty = sha256(""); let salt = derive(early, "derived", empty, 32);
    let hand = auth(salt, shared); let hh = sha256(hello); let hs = derive(hand, "s hs traffic", hh, 32);
    var tmp = Session { .. }; install(tmp, hs); var plain: u8[>..] = [];
    if !decrypt(tmp, record, 22, plain) { return false; }
    var tx = Session { .. };
    var reply: u8[>..] = [];
    return authenticate(c, tx, reply, hello, hand, hs, plain, host, trust, now, "", "");
}
// TLS 1.3 EncryptedExtensions, limited to SNI acknowledgement and RFC 7301 h2.
fn extensions_ok(s: const u8[:], require_h2: bool) -> bool {
    if s.len < 6 || s[0] != 8 || big(s, 1, 3) != s.len - 4 || big(s, 4, 2) != s.len - 6 { return false; }
    var pos = 6; var sni = false; var selected = false;
    while pos < s.len {
        if pos + 4 > s.len { return false; }
        let kind = big(s, pos, 2); let n = big(s, pos + 2, 2); pos += 4;
        if pos + n > s.len { return false; }
        if kind == 0 && !sni && n == 0 { sni = true; }
        else if kind == 16 && !selected && s[pos..pos + n] == "\0\x03\x02h2" { selected = true; }
        else { return false; }
        pos += n;
    }
    return selected == require_h2;
}
fn authenticate(c: Session&, tx: Session&, reply: u8[>..]&, hello: const u8[:], hand: const u8[:], hs: const u8[:], s: const u8[:], host: const u8[:], trust: const u8[:], now: i64, leaf: const u8[:], seed: const u8[:], require_h2: bool = false) -> bool {
    let zeros: u8[32] = [0; 32];
    let empty = sha256("");
    var cert = 4 + big(s, 1, 3);
    if cert < 6 || s.len < cert + 14 || !extensions_ok(s[..cert], require_h2) { return false; }
    if leaf.len != 0 {
        let end = cert + 4 + big(s, cert + 1, 3);
        if end + 14 > s.len || !requests_scheme(s[cert..end], client_scheme(seed)) { return false; }
        cert = end;
    }
    if s[cert] != 11 || s[cert + 4] != 0 { return false; }
    let length = big(s, cert + 5, 3);
    let cv = cert + 8 + length;
    if length < 6 || cv + 8 > s.len || big(s, cert + 1, 3) != length + 4 || s[cv] != 15 { return false; }
    let scheme = big(s, cv + 4, 2);
    let size = big(s, cv + 6, 2);
    let finish = cv + 8 + size;
    if finish + 36 != s.len || big(s, cv + 1, 3) != size + 4 || big(s, finish, 4) != 0x14000020 { return false; }
    var key: u8[65] = [0; 65];
    let key_size = if scheme == 0x0807 { 32 } else { 65 };
    if !server_path(s[cert + 8..cv], trust, host, now, scheme, key[..key_size]) { return false; }
    var transcript = str(hello); transcript.append(s[..cv]); var signed = str("");
    for j in 64 { signed.push(32); } signed.append("TLS 1.3, server CertificateVerify"); signed.push(0);
    let cert_hash = sha256(transcript); signed.append(cert_hash);
    if scheme == 0x0807 {
        if !verify_signature(key[..32], signed, s[cv + 8..finish]) { return false; }
    } else if !crypto_x509::p256_verify(key, signed, s[cv + 8..finish]) { return false; }
    transcript.append(s[cv..finish]); let finish_key = derive(hs, "finished", "", 32);
    let verify_hash = sha256(transcript); let expected = auth(finish_key, verify_hash);
    var mismatch: u8 = 0; for i in 32 { mismatch |= expected[i] ^ s[finish + 4 + i]; } if mismatch != 0 { return false; }
    transcript.append(s[finish..]); let full = sha256(transcript);
    let next = derive(hand, "derived", empty, 32); let master = auth(next, zeros);
    let hh = sha256(hello);
    let client_hs = derive(hand, "c hs traffic", hh, 32);
    let client_key = derive(client_hs, "finished", "", 32);
    var finished: u8[>..] = [];
    if leaf.len != 0 && !client_proof(leaf, seed, transcript, finished) { return false; }
    let client_hash = sha256(transcript);
    let tag = auth(client_key, client_hash);
    let header: u8[4] = [20, 0, 0, 32];
    finished.append(header);
    finished.append(tag);
    var pending = Session { .. };
    install(pending, client_hs);
    if !protect(pending, 22, finished, reply) { return false; }
    let outgoing = derive(master, "c ap traffic", full, 32);
    install(tx, outgoing);
    let application = derive(master, "s ap traffic", full, 32); install(c, application); return true;
}

// RFC 7748 section 5. The two adjacent ladder points use X/Z coordinates.
fn swap_field(a: Field&, b: Field&, bit: i64) {
    for i in 17 {
        let delta = (a.a[i] ^ b.a[i]) & (0 - bit);
        a.a[i] ^= delta;
        b.a[i] ^= delta;
    }
}
fn x25519(scalar: const u8[:], peer: const u8[:], out: u8[:]) -> bool {
    if scalar.len != 32 || peer.len != 32 || out.len != 32 { return false; }
    var k: u8[32] = [0; 32];
    for i in 32 { k[i] = scalar[i]; }
    k[0] &= 248;
    k[31] = (k[31] & 127) | 64;
    var u = ZERO;
    for j in 255 { u.a[j / 15] |= (((peer[j / 8] as i64) >> (j % 8)) & 1) << (j % 15); }
    u = reduce_field(u);
    var x = ONE;
    var z = ZERO;
    var next_x = u;
    var next_z = ONE;
    var last: i64 = 0;
    var a24 = ZERO;
    a24.a[0] = 121665 % 32768;
    a24.a[1] = 3;
    for i in 255 {
        let j = 254 - i;
        let bit = ((k[j / 8] as i64) >> (j % 8)) & 1;
        swap_field(x, next_x, last ^ bit);
        swap_field(z, next_z, last ^ bit);
        last = bit;
        let a = plus(x, z);
        let b = sub(x, z);
        let aa = mul(a, a);
        let bb = mul(b, b);
        let e = sub(aa, bb);
        let da = mul(sub(next_x, next_z), a);
        let cb = mul(plus(next_x, next_z), b);
        let sum = plus(da, cb);
        let diff = sub(da, cb);
        next_x = mul(sum, sum);
        next_z = mul(u, mul(diff, diff));
        x = mul(aa, bb);
        z = mul(e, plus(aa, mul(a24, e)));
    }
    // The low scalar bit is clamped to zero, so no final exchange is needed.
    var exp: u8[32] = [255; 32];
    exp[0] = 235;
    exp[31] = 127;
    let result = mul(x, power(z, exp));
    var bits: i64 = 0;
    for i in 17 { bits |= result.a[i]; }
    if bits == 0 { return false; }
    var encoded: u8[32] = [0; 32];
    for i in 255 { encoded[i / 8] |= ((((result.a[i / 15] >> (i % 15)) & 1) << (i % 8))) as! u8; }
    for i in 32 { out[i] = encoded[i]; }
    return true;
}

fn put16(buf: u8[>..]&, value: i64) {
    buf.push((value >> 8) as! u8);
    buf.push(value as! u8);
}
fn protect(tx: Session&, kind: u8, data: const u8[:], wire: u8[>..]&) -> bool {
    if !tx.live || tx.seq == 0xffffffffffffffff || data.len > 16384 { return false; }
    var nonce = tx.iv;
    for j in 8 { nonce[11 - j] ^= (tx.seq >> (8 * j)) as! u8; }
    var packet: u8[>..] = [];
    packet.push(23);
    put16(packet, 771);
    put16(packet, data.len + 17);
    var content = str(data);
    content.push(kind);
    var cipher: u8[>..] = [];
    if !seal_message(tx.key, nonce, packet, content, cipher) { return false; }
    wire.append(packet);
    wire.append(cipher);
    tx.seq += 1;
    return true;
}
fn write_all(fd: i64, bytes: const u8[:]) -> bool {
    var off = 0;
    while off < bytes.len {
        let n = net::write(fd, bytes[off..]);
        if n <= 0 { return false; }
        off += n;
    }
    return true;
}
fn receive_record(fd: i64, wire: u8[>..]&) -> bool {
    wire.clear();
    while wire.len < 5 { if net::read(fd, wire, 5 - wire.len) <= 0 { return false; } }
    let end = 5 + big(wire, 3, 2);
    if end <= 5 || end > 16645 || big(wire, 1, 2) != 771 { return false; }
    while wire.len < end { if net::read(fd, wire, end - wire.len) <= 0 { return false; } }
    return true;
}
fn client_hello(host: const u8[:], random: const u8[:], point: const u8[:], hello: u8[>..]&, require_h2: bool = false) -> bool {
    if hello.len != 0 || random.len != 32 || point.len != 32 || host.len == 0 || host.len > 253 { return false; }
    for ch in host { if !((ch >= 97 && ch <= 122) || (ch >= 48 && ch <= 57) || ch == 45 || ch == 46) { return false; } }
    var ext: u8[>..] = [];
    if crypto_x509::dns_name(host) {
        put16(ext, 0);
        put16(ext, host.len + 5);
        put16(ext, host.len + 3);
        ext.push(0);
        put16(ext, host.len);
        ext.append(host);
    }
    // supported_versions, supported_groups, signature_algorithms and key_share
    let offers: u8[35] = [0, 43, 0, 3, 2, 3, 4, 0, 10, 0, 4, 0, 2, 0, 29, 0, 13, 0, 6, 0, 4, 8, 7, 4, 3, 0, 51, 0, 38, 0, 36, 0, 29, 0, 32];
    ext.append(offers);
    ext.append(point);
    if require_h2 { ext.append("\0\x10\0\x05\0\x03\x02h2"); }
    put16(hello, 256);
    put16(hello, 43 + ext.len);
    put16(hello, 771);
    hello.append(random);
    let suite: u8[7] = [0, 0, 2, 19, 3, 1, 0];
    hello.append(suite);
    put16(hello, ext.len);
    hello.append(ext);
    return true;
}
// This offer has no legacy session ID. Exactly two extensions may be selected.
fn server_share(s: const u8[:], peer: u8[:]) -> bool {
    if s.len != 90 || peer.len != 32 || big(s, 0, 4) != 0x02000056 || big(s, 4, 2) != 771 || big(s, 38, 4) != 0x00130300 || big(s, 42, 2) != 46 { return false; }
    let retry: u8[32] = [207, 33, 173, 116, 229, 154, 97, 17, 190, 29, 140, 2, 30, 101, 184, 145, 194, 162, 17, 22, 122, 187, 140, 94, 7, 158, 9, 226, 200, 168, 51, 156];
    if s[6..38] == retry[..] { return false; }
    let version = if big(s, 44, 2) == 43 { 44 } else { 84 };
    let share = if version == 44 { 50 } else { 44 };
    if big(s, version, 4) != 0x002b0002 || big(s, version + 4, 2) != 772 { return false; }
    if big(s, share, 4) != 0x00330024 || big(s, share + 4, 4) != 0x001d0020 { return false; }
    for i in 32 { peer[i] = s[share + 8 + i]; }
    return true;
}
struct Channel { rx: Session = Session { .. }, tx: Session = Session { .. } }
fn reset(channel: Channel&) {
    close(channel.rx);
    close(channel.tx);
}
fn handshake(fd: i64, host: const u8[:], trust: const u8[:], now: i64, channel: Channel&) -> bool {
    return negotiate(fd, host, trust, now, "", "", channel);
}
fn mutual(fd: i64, host: const u8[:], trust: const u8[:], now: i64, leaf: const u8[:], seed: const u8[:], channel: Channel&) -> bool {
    if leaf.len == 0 || leaf.len > 16000 || client_scheme(seed) == 0 { reset(channel); return false; }
    return negotiate(fd, host, trust, now, leaf, seed, channel);
}
fn mutual_h2(fd: i64, host: const u8[:], trust: const u8[:], now: i64, leaf: const u8[:], seed: const u8[:], channel: Channel&) -> bool {
    if leaf.len == 0 || leaf.len > 16000 || client_scheme(seed) == 0 { reset(channel); return false; }
    return negotiate(fd, host, trust, now, leaf, seed, channel, true);
}
fn negotiate(fd: i64, host: const u8[:], trust: const u8[:], now: i64, leaf: const u8[:], seed: const u8[:], channel: Channel&, require_h2: bool = false) -> bool {
    reset(channel);
    var entropy: u8[64] = [0; 64];
    if fd <= 0 || (trust.len != 32 && (trust.len < 128 || trust.len > 16384 || trust[0] != 48)) || !random_bytes(entropy[..]) { return false; }
    var base: u8[32] = [0; 32];
    base[0] = 9;
    var point: u8[32]  = [0; 32];
    var hello: u8[>..] = [];
    if !x25519(entropy[32..], base, point) || !client_hello(host, entropy[..32], point, hello, require_h2) { return false; }
    var packet: u8[>..] = [];
    packet.push(22);
    put16(packet, 769);
    put16(packet, hello.len);
    packet.append(hello);
    if !write_all(fd, packet) || !receive_record(fd, packet) || packet[0] != 22 { return false; }
    var peer:   u8[32] = [0; 32];
    var shared: u8[32] = [0; 32];
    if !server_share(packet[5..], peer) || !x25519(entropy[32..], peer, shared) { return false; }
    hello.append(packet[5..]);
    let zeros: u8[32] = [0; 32];
    let early = auth(zeros, zeros);
    let empty = sha256("");
    let salt = derive(early, "derived", empty, 32);
    let hand = auth(salt, shared);
    let hh = sha256(hello);
    let hs = derive(hand, "s hs traffic", hh, 32);
    var tmp = Session { .. };
    install(tmp, hs);
    var plain: u8[>..] = [];
    var offset = 0;
    var count = 0;
    let types: u8[5] = [8, 13, 11, 15, 20];
    for step in 32 {
        if !receive_record(fd, packet) { return false; }
        if step == 0 && packet.len == 6 && packet[0] == 20 && packet[5] == 1 { continue; }
        let before = plain.len;
        if !decrypt(tmp, packet, 22, plain) || plain.len == before || plain.len > 65536 { return false; }
        while offset + 4 <= plain.len {
            if count == 1 && leaf.len == 0 { count += 1; }
            if plain[offset] != types[count] { return false; }
            let end = offset + 4 + big(plain, offset + 1, 3);
            if end > plain.len { break; }
            offset = end;
            count += 1;
            if count == 5 {
                var reply: u8[>..] = [];
                if end != plain.len || !authenticate(channel.rx, channel.tx, reply, hello, hand, hs, plain, host, trust, now, leaf, seed, require_h2) { return false; }
                if !write_all(fd, reply) { reset(channel); return false; }
                return true;
            }
        }
    }
    return false;
}
fn send(fd: i64, channel: Channel&, data: const u8[:]) -> bool {
    var packet: u8[>..] = [];
    if !protect(channel.tx, 23, data, packet) || !write_all(fd, packet) { reset(channel); return false; }
    return true;
}
fn receive(fd: i64, channel: Channel&, data: u8[>..]&) -> bool {
    var packet: u8[>..] = [];
    if !channel.rx.live || !receive_record(fd, packet) || !read(channel.rx, packet, data) { reset(channel); return false; }
    return true;
}
fn shutdown(fd: i64, channel: Channel&) -> bool {
    var packet: u8[>..] = [];
    let alert: u8[2] = [1, 0];
    let ok = protect(channel.tx, 21, alert, packet) && write_all(fd, packet);
    reset(channel);
    return ok;
}

// Fixed iteration count for private scalars. No constant-time guarantee from the compiler.
fn public_point(scalar: const u8[:]) -> u8[32] {
    let base, valid = unpack(BASE);
    assert(valid);
    var p = identity();
    for j in 256 {
        let bit = 255 - j;
        p = add_point(p, p);
        var q = add_point(p, base);
        let take = ((scalar[bit / 8] as i64) >> (bit % 8)) & 1;
        swap_field(p.x, q.x, take);
        swap_field(p.y, q.y, take);
        swap_field(p.z, q.z, take);
        swap_field(p.t, q.t, take);
    }
    var exp: u8[32] = [255; 32];
    exp[0] = 235;
    exp[31] = 127;
    let inv = power(p.z, exp);
    let x = mul(p.x, inv);
    let y = mul(p.y, inv);
    var encoded: u8[32] = [0; 32];
    for i in 255 { encoded[i / 8] |= (((y.a[i / 15] >> (i % 15)) & 1) << (i % 8)) as! u8; }
    encoded[31] |= ((x.a[0] & 1) << 7) as! u8;
    return encoded;
}
// Little-endian reduction modulo the Ed25519 subgroup order.
fn scalar_mod(bytes: const u8[:]) -> u8[32] {
    var r: u8[32] = [0; 32];
    for j in bytes.len * 8 {
        let k = bytes.len * 8 - 1 - j;
        var carry = ((bytes[k / 8] as i64) >> (k % 8)) & 1;
        var diff:   u8[32] = [0; 32];
        var borrow: i64    = 0;
        for i in 32 {
            let v = 2 * (r[i] as i64) + carry;
            r[i] = v as! u8;
            carry = v >> 8;
            let d = 256 + (r[i] as i64) - ORDER[i] - borrow;
            diff[i] = d as! u8;
            borrow = 1 - (d >> 8);
        }
        let mask = (255 * borrow) as! u8;
        for i in 32 { r[i] = (r[i] & mask) | (diff[i] & ~mask); }
    }
    return r;
}
fn sign_ed25519(seed: const u8[:], key: const u8[:], message: const u8[:], signature: u8[:]) -> bool {
    if seed.len != 32 || key.len != 32 || signature.len != 64 { return false; }
    var expanded = sha512(seed);
    expanded[0] &= 248;
    expanded[31] = (expanded[31] & 63) | 64;
    let pk = public_point(expanded[..32]);
    if key != pk[..] { return false; }
    var input = str(expanded[32..]);
    input.append(message);
    let digest = sha512(input);
    let r = scalar_mod(digest);
    let point = public_point(r);
    var challenge = str(point[..]);
    challenge.append(pk);
    challenge.append(message);
    let hash = sha512(challenge);
    let h = scalar_mod(hash);
    var acc: i64[64] = [0; 64];
    for i in 32 {
        acc[i] += r[i];
        for j in 32 { acc[i + j] += (h[i] as i64) * expanded[j]; }
    }
    var bytes: u8[64] = [0; 64];
    for i in 64 {
        bytes[i] = acc[i] as! u8;
        if i < 63 { acc[i + 1] += acc[i] >> 8; }
    }
    let s = scalar_mod(bytes);
    for i in 32 { signature[i] = point[i]; signature[32 + i] = s[i]; }
    return true;
}

// In-handshake CertificateRequest with empty context. No post-handshake auth.
fn requests_ed25519(s: const u8[:]) -> bool {
    return requests_scheme(s, 0x0807);
}
fn requests_scheme(s: const u8[:], wanted: i64) -> bool {
    if wanted != 0x0807 && wanted != 0x0403 { return false; }
    if s.len < 15 || s[0] != 13 || big(s, 1, 3) != s.len - 4 || s[4] != 0 || big(s, 5, 2) != s.len - 7 { return false; }
    var off = 7;
    var seen: i64 = 0;
    var found = false;
    while off < s.len {
        if off + 4 > s.len { return false; }
        let kind = big(s, off, 2);
        let size = big(s, off + 2, 2);
        off += 4;
        let end = off + size;
        if end > s.len || (kind != 13 && kind != 47 && kind != 50 && kind != 5 && kind != 18) { return false; }
        let flag: i64 = 1 << kind;
        if (seen & flag) != 0 { return false; }
        seen |= flag;
        if kind == 13 || kind == 50 {
            if size < 4 || size % 2 != 0 || big(s, off, 2) != size - 2 { return false; }
            var has = false;
            for i in (size - 2) / 2 { if big(s, off + 2 + i * 2, 2) == wanted { has = true; } }
            if !has { return false; }
            if kind == 13 { found = true; }
        } else if kind == 47 {
            if size < 5 || big(s, off, 2) != size - 2 { return false; }
            var at = off + 2;
            while at < end {
                let n = big(s, at, 2);
                if n <= 0 || at + 2 + n > end { return false; }
                at += 2 + n;
            }
        } else if size != 0 { return false; }
        off = end;
    }
    return found;
}
// RFC 5915 ECPrivateKey with namedCurve P-256 and uncompressed publicKey.
// The other accepted format is the legacy raw 32-byte Ed25519 seed.
fn client_scheme(secret: const u8[:]) -> i64 {
    if secret.len == 32 { return 0x0807; }
    if secret.len != 121 || secret[..7] != "\x30\x77\x02\x01\x01\x04\x20" { return 0; }
    if secret[39..56] != "\xa0\x0a\x06\x08\x2a\x86\x48\xce\x3d\x03\x01\x07\xa1\x44\x03\x42\x00" || secret[56] != 4 { return 0; }
    return 0x0403;
}
fn client_proof(leaf: const u8[:], seed: const u8[:], transcript: u8[>..]&, flight: u8[>..]&) -> bool {
    if leaf.len == 0 || leaf.len > 16000 || client_scheme(seed) == 0 { return false; }
    var doc = Span { 0, 0, leaf.len };
    var outer = Span { .. };
    var t = Span { .. };
    var part = Span { .. };
    var spki = Span { .. };
    var key = Span { .. };
    if !tlv(leaf, doc, 48, outer) || doc.pos != doc.end || !tlv(leaf, outer, 48, t) { return false; }
    if !tlv(leaf, t, 160, part) || !tlv(leaf, t, 2, part) { return false; }
    for i in 4 { if !tlv(leaf, t, 48, part) { return false; } }
    if !tlv(leaf, t, 48, spki) { return false; }
    let scheme = client_scheme(seed);
    if scheme == 0x0403 {
        if !tlv(leaf, spki, 48, part) || leaf[part.first..part.end] != "\x06\x07\x2a\x86\x48\xce\x3d\x02\x01\x06\x08\x2a\x86\x48\xce\x3d\x03\x01\x07" { return false; }
    } else if !algorithm(leaf, spki) { return false; }
    if !tlv(leaf, spki, 3, key) || key.first >= key.end || leaf[key.first] != 0 || spki.pos != spki.end { return false; }
    let point = leaf[key.first + 1..key.end];
    if scheme == 0x0403 && seed[56..] != point { return false; }
    var msg = str("");
    put16(msg, 0x0b00);
    put16(msg, leaf.len + 9);
    put16(msg, 0);
    put16(msg, leaf.len + 5);
    msg.push(0);
    put16(msg, leaf.len);
    msg.append(leaf);
    put16(msg, 0);
    var hash = sha256_init();
    sha256_update(hash, transcript);
    sha256_update(hash, msg);
    let digest = sha256_final(hash);
    var signed = str("");
    for i in 64 { signed.push(32); }
    signed.append("TLS 1.3, client CertificateVerify");
    signed.push(0);
    signed.append(digest);
    var signature = str("");
    if scheme == 0x0403 {
        if !crypto_ecdsa::sign_p256(seed[7..39], point, signed, signature) { return false; }
    } else {
        var sig: u8[64] = [0; 64];
        if !sign_ed25519(seed, point, signed, sig) { return false; }
        signature.append(sig);
    }
    put16(msg, 0x0f00);
    put16(msg, signature.len + 4);
    put16(msg, scheme);
    put16(msg, signature.len);
    msg.append(signature);
    flight.append(msg);
    transcript.append(msg);
    return true;
}

// CertificateEntry vectors with empty per-entry extensions. An optional
// transmitted root must equal the local anchor and is never trusted on its own.
fn server_path(entries: const u8[:], trust: const u8[:], host: const u8[:], now: i64, scheme: i64, key: u8[:]) -> bool {
    var offsets: i64[3] = [0; 3];
    var ends:    i64[3] = [0; 3];
    var count = 0;
    var pos = 0;
    while pos < entries.len {
        if count >= 3 { return false; }
        let len = big(entries, pos, 3);
        let stop = pos + 3 + len;
        if len < 1 || len > 16384 || big(entries, stop, 2) != 0 { return false; }
        offsets[count] = pos + 3;
        ends[count] = stop;
        pos = stop + 2;
        count += 1;
    }
    if count == 0 { return false; }
    let leaf = entries[offsets[0]..ends[0]];
    if scheme == 0x0807 {
        return count == 1 && trust.len == 32 && key.len == 32 && validate_chain(leaf, trust, host, now, key);
    }
    if scheme != 0x0403 || trust.len <= 32 || key.len != 65 { return false; }
    if count > 1 && entries[offsets[count - 1]..ends[count - 1]] == trust { count -= 1; }
    if count > 2 { return false; }
    let intermediate = if count == 2 { entries[offsets[1]..ends[1]] } else { "" };
    return crypto_x509::validate_p256(leaf, intermediate, trust, host, now, key);
}
