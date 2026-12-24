//! Whether a package is the one its author signed. A host installs what it is
//! given; this is how it finds out whether what it was given is what was
//! signed, before anything inside it runs.

const std = @import("std");

pub const Ed25519 = std.crypto.sign.Ed25519;

pub const public_key_bytes = Ed25519.PublicKey.encoded_length;
pub const signature_bytes = Ed25519.Signature.encoded_length;

/// True when the signature is this key's signature over exactly these bytes.
/// A key or a signature of the wrong length is a no rather than an error: a
/// caller asking about bytes it does not have is asking about a package that
/// has not been signed.
pub fn verify(bytes: []const u8, public_key: []const u8, signature: []const u8) bool {
    if (public_key.len != public_key_bytes or signature.len != signature_bytes) return false;
    const key = Ed25519.PublicKey.fromBytes(public_key[0..public_key_bytes].*) catch return false;
    const held = Ed25519.Signature.fromBytes(signature[0..signature_bytes].*);
    held.verify(bytes, key) catch return false;
    return true;
}

const t = std.testing;

test "a package verifies against the key that signed it and nothing else" {
    const pair = Ed25519.KeyPair.generate(null);
    const package = "a package's bytes, whatever they are";
    const signature = try pair.sign(package, null);

    try t.expect(verify(package, &pair.public_key.toBytes(), &signature.toBytes()));

    // One byte different is a different package.
    var tampered: [36]u8 = undefined;
    @memcpy(&tampered, package);
    tampered[tampered.len / 2] ^= 0x01;
    try t.expect(!verify(&tampered, &pair.public_key.toBytes(), &signature.toBytes()));

    // Another key's signature over the same bytes is not this key's.
    const other = Ed25519.KeyPair.generate(null);
    try t.expect(!verify(package, &other.public_key.toBytes(), &signature.toBytes()));

    // And a key or a signature that is not one answers no rather than tripping.
    try t.expect(!verify(package, "short", &signature.toBytes()));
    try t.expect(!verify(package, &pair.public_key.toBytes(), "short"));
}
