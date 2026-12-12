namespace etcd_uuid;

import std;
import os;

fn uuid_diagnostic(s: const u8[:]) -> const u8[:] {
    if s.len != 36 { return "length"; }
    for i in 36 { if i == 8 || i == 13 || i == 18 || i == 23 { if s[i] != '-' { return "separator"; } }
        else if ascii::hex_value(s[i]) < 0 { return "digit"; } }
    return "";
}
fn parse_uuid(s: const u8[:], out: u8[:]) -> bool {
    if out.len != 16 || uuid_diagnostic(s).len != 0 { return false; }
    var n = 0;
    for c in s { if c != '-' { let v = ascii::hex_value(c) as u8; if n % 2 == 0 { out[n / 2] = v * 16; } else { out[n / 2] += v; } n += 1; } }
    return true;
}
fn v4(bytes: u8[:]) -> bool {
    if bytes.len != 16 { return false; }
    bytes[6] = (bytes[6] & 15) | 64; bytes[8] = (bytes[8] & 63) | 128; return true;
}
fn render(bytes: const u8[:], out: u8[>..]&) -> bool {
    if bytes.len != 16 { return false; }
    let hex = "0123456789abcdef";
    for i in 16 { if i == 4 || i == 6 || i == 8 || i == 10 { out.push('-'); }
        out.push(hex[bytes[i] / 16]); out.push(hex[bytes[i] % 16]); } return true;
}

// Keep input and output separate so a failed entropy read cannot publish a UUID.
fn from_entropy(source: const u8[:], ready: bool, out: u8[>..]&) -> bool {
    if !ready || source.len != 16 { return false; }
    var bytes: u8[16] = [0; 16];
    for i in 16 { bytes[i] = source[i]; }
    if !v4(bytes) { return false; }
    var text = str("");
    if !render(bytes, text) { return false; }
    out.clear(); out.append(text);
    return true;
}
fn new_v4(out: u8[>..]&) -> bool {
    var bytes: u8[16] = [0; 16];
    let ready = random_bytes(bytes);
    return from_entropy(bytes, ready, out);
}
