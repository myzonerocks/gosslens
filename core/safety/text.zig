//! Reading text with no camera: the normalisation any classifier needs,
//! because obfuscated text is how a filter is walked past, and the findings a
//! pattern can honestly carry alone. A pattern is not a model, so what is here
//! reports what it matched and the rest waits for weights.

const std = @import("std");
const evidence = @import("evidence.zig");
const taxonomy = @import("taxonomy.zig");

/// The longest text one call reads. A caller with more splits it, because a
/// bound a caller can raise is not a bound.
pub const max_text = 1 << 16;

/// Folds text toward what it is pretending not to be: zero-width characters
/// dropped, digits and symbols standing in for letters restored, runs
/// collapsed, lower-cased. Crude on purpose and the same crudeness both sides
/// of a comparison, so "fr33 m0n3y" and "free money" arrive as one sentence.
pub fn normalise(text: []const u8, out: []u8) usize {
    var at: usize = 0;
    var last: u8 = 0;
    var i: usize = 0;
    while (i < text.len and at < out.len) {
        const c = text[i];
        // Zero-width and directional marks are invisible and so are only ever
        // there to break a match.
        if (c == 0xE2 and i + 2 < text.len and text[i + 1] == 0x80) {
            const third = text[i + 2];
            if (third >= 0x8B and third <= 0x8F) {
                i += 3;
                continue;
            }
        }
        if (c == 0xEF and i + 2 < text.len and text[i + 1] == 0xBB and text[i + 2] == 0xBF) {
            i += 3;
            continue;
        }
        i += 1;
        const folded: u8 = switch (c) {
            'A'...'Z' => c + 32,
            'a'...'z' => c,
            '0' => 'o',
            '1', '!', '|' => 'l',
            '3' => 'e',
            '4', '@' => 'a',
            '5', '$' => 's',
            '7' => 't',
            '8' => 'b',
            '9' => 'g',
            '2' => 'z',
            '6' => 'g',
            else => ' ',
        };
        if (folded == ' ') {
            if (last == ' ' or at == 0) continue;
        }
        out[at] = folded;
        at += 1;
        last = folded;
    }
    while (at > 0 and out[at - 1] == ' ') at -= 1;
    return at;
}

fn holds(text: []const u8, needle: []const u8) bool {
    return std.mem.indexOf(u8, text, needle) != null;
}

fn countAny(text: []const u8, needles: []const []const u8) u32 {
    var found: u32 = 0;
    for (needles) |needle| {
        if (holds(text, needle)) found += 1;
    }
    return found;
}

const urgency = [_][]const u8{ "urgent", "immediately", "right now", "act now", "final notice", "last chance", "within hours", "expires today" };
const payment = [_][]const u8{ "wire transfer", "gift card", "bitcoin", "crypto wallet", "bank details", "send money", "payment link", "seed phrase" };
const lure = [_][]const u8{ "you have won", "claim your prize", "verify your account", "confirm your password", "unusual activity", "suspended account", "tax refund", "free money" };

/// How strongly the text reads as a scam, from zero to one, and nothing when
/// it does not. A scam is a shape rather than a word: urgency, a way to pay,
/// and a reason to hurry, which is why no single list decides it.
pub fn scam(normalised: []const u8) f32 {
    const a = countAny(normalised, &urgency);
    const b = countAny(normalised, &payment);
    const c = countAny(normalised, &lure);
    var shapes: u32 = 0;
    if (a > 0) shapes += 1;
    if (b > 0) shapes += 1;
    if (c > 0) shapes += 1;
    if (shapes < 2) return 0;
    const hits = @min(a + b + c, 6);
    return @as(f32, @floatFromInt(shapes)) / 3.0 * (0.6 + 0.4 * @as(f32, @floatFromInt(hits)) / 6.0);
}

/// Whether the text carries a way to reach a person: an address with an at
/// sign and a dot after it, or a run of digits long enough to be a number.
pub fn contact(normalised: []const u8, raw: []const u8) bool {
    if (std.mem.indexOfScalar(u8, raw, '@')) |at| {
        if (at > 0 and std.mem.indexOfScalarPos(u8, raw, at, '.') != null) return true;
    }
    _ = normalised;
    var run: u32 = 0;
    for (raw) |c| {
        if (c >= '0' and c <= '9') {
            run += 1;
            if (run >= 9) return true;
        } else if (c != ' ' and c != '-' and c != '(' and c != ')' and c != '+') {
            run = 0;
        }
    }
    return false;
}

/// Whether the text carries something that looks like a secret: a long run
/// mixing cases and digits with no spaces, which is what a key looks like and
/// what a word never does.
pub fn credential(raw: []const u8) bool {
    var upper: u32 = 0;
    var lower: u32 = 0;
    var digit: u32 = 0;
    var run: u32 = 0;
    for (raw) |c| {
        const wordy = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_' or c == '-';
        if (wordy) {
            run += 1;
            if (c >= 'A' and c <= 'Z') upper += 1;
            if (c >= 'a' and c <= 'z') lower += 1;
            if (c >= '0' and c <= '9') digit += 1;
            if (run >= 24 and upper > 0 and lower > 0 and digit > 0) return true;
        } else {
            run = 0;
            upper = 0;
            lower = 0;
            digit = 0;
        }
    }
    return false;
}

/// Whether a run of digits passes the check a card number carries. This is
/// the difference between a pattern and a guess: sixteen digits is a
/// coincidence, sixteen digits that satisfy the checksum printed on every
/// payment card is not.
pub fn luhn(digits: []const u8) bool {
    if (digits.len < 13 or digits.len > 19) return false;
    var total: u32 = 0;
    var double = false;
    var i = digits.len;
    while (i > 0) {
        i -= 1;
        const c = digits[i];
        if (c < '0' or c > '9') return false;
        var value: u32 = c - '0';
        if (double) {
            value *= 2;
            if (value > 9) value -= 9;
        }
        total += value;
        double = !double;
    }
    return total % 10 == 0;
}

/// Whether the text holds a card number: a run of digits, spaces and dashes
/// long enough to be one, whose digits pass the checksum.
pub fn cardNumber(raw: []const u8) bool {
    var digits: [19]u8 = undefined;
    var len: usize = 0;
    for (raw) |c| {
        if (c >= '0' and c <= '9') {
            if (len < digits.len) {
                digits[len] = c;
                len += 1;
            } else {
                // A longer run than any card is not a card, and restarting at
                // this digit is what finds one that follows a long number.
                len = 1;
                digits[0] = c;
            }
            continue;
        }
        if (c == ' ' or c == '-') continue;
        if (len >= 13 and luhn(digits[0..len])) return true;
        len = 0;
    }
    return len >= 13 and luhn(digits[0..len]);
}

const document_words = [_][]const u8{
    "passport",
    "driving licence",
    "drivers license",
    "driving license",
    "identity card",
    "national insurance",
    "social security",
    "date of birth",
    "place of birth",
    "date of issue",
    "date of expiry",
    "nationality",
};

/// Whether the text reads like a document nobody meant to photograph. Two
/// signals, and either alone is enough: the words a document prints on itself,
/// or the machine-readable band a travel document carries, which is a long run
/// of upper-case letters and angle brackets and looks like nothing else.
pub fn identityDocument(normalised: []const u8, raw: []const u8) bool {
    var words: u32 = 0;
    for (document_words) |word| {
        if (holds(normalised, word)) words += 1;
    }
    if (words >= 2) return true;
    // The machine-readable zone: angle brackets padding a line of capitals.
    var run: u32 = 0;
    var fillers: u32 = 0;
    for (raw) |c| {
        if ((c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '<') {
            run += 1;
            if (c == '<') fillers += 1;
            if (run >= 30 and fillers >= 3) return true;
        } else if (c != ' ') {
            run = 0;
            fillers = 0;
        }
    }
    return false;
}

/// Everything a pattern can say about this text, written into `analysis`. The
/// calibration is raw throughout: these are matches, and a match is not a
/// probability until a corpus says what it is.
pub fn observe(raw: []const u8, normalised: []const u8, start_us: i64, end_us: i64, analysis: *evidence.Analysis) void {
    const add = struct {
        fn one(a: *evidence.Analysis, name: []const u8, score: f32, from: i64, to: i64) void {
            const category = taxonomy.byName(name) orelse return;
            a.add(.{
                .category = category.id,
                .score = std.math.clamp(score, 0, 1),
                .calibration = .raw,
                .start_us = from,
                .end_us = to,
            });
        }
    };
    const s = scam(normalised);
    if (s > 0) add.one(analysis, "speech.scam", s, start_us, end_us);
    if (contact(normalised, raw)) add.one(analysis, "privacy.contact", 1, start_us, end_us);
    if (credential(raw)) add.one(analysis, "privacy.credential", 1, start_us, end_us);
    if (cardNumber(raw)) add.one(analysis, "privacy.credential", 1, start_us, end_us);
    if (identityDocument(normalised, raw)) add.one(analysis, "privacy.document", 1, start_us, end_us);
}

const t = std.testing;

test "obfuscated text folds to what it is pretending not to be" {
    var buf: [64]u8 = undefined;
    const a = buf[0..normalise("fr33  m0n3y", &buf)];
    try t.expectEqualStrings("free money", a);
    var other: [64]u8 = undefined;
    const b = other[0..normalise("FREE MONEY", &other)];
    try t.expectEqualStrings("free money", b);
}

test "an invisible character cannot break a match" {
    var buf: [64]u8 = undefined;
    // A zero-width space between the words, and a byte-order mark in front.
    const hidden = "\xEF\xBB\xBFfree\xE2\x80\x8Bmoney";
    const a = buf[0..normalise(hidden, &buf)];
    try t.expectEqualStrings("freemoney", a);
}

test "a scam is a shape, so one list alone decides nothing" {
    var buf: [256]u8 = undefined;
    const only_urgent = buf[0..normalise("please reply urgent", &buf)];
    try t.expectEqual(@as(f32, 0), scam(only_urgent));
    var two: [256]u8 = undefined;
    const shaped = two[0..normalise("URGENT: verify your account immediately or it will be suspended, send bank details", &two)];
    try t.expect(scam(shaped) > 0.5);
    var three: [256]u8 = undefined;
    const worst = three[0..normalise("you have won, act now, send a gift card urgently to claim your prize", &three)];
    try t.expect(scam(worst) > scam(shaped));
}

test "a way to reach a person is found and ordinary prose is not" {
    var buf: [256]u8 = undefined;
    const plain = "the quick brown fox jumps over the lazy dog";
    _ = normalise(plain, &buf);
    try t.expect(!contact(&buf, plain));
    try t.expect(contact(&buf, "write to me at someone@example.com"));
    try t.expect(contact(&buf, "ring 020 7946 0958 after six"));
    try t.expect(!contact(&buf, "the year 2026 and the number 42"));
}

test "a secret is found by its shape and a sentence is not" {
    try t.expect(credential("token AKIA7f3Qd9zR1mWxP0bLtYuE2v live"));
    try t.expect(!credential("the quick brown fox jumps over the lazy dog again and again"));
    try t.expect(!credential("averylongwordwithnodigitsorcapitalsatallhere"));
}

test "a scam, a contact and a secret all land as raw observations" {
    var buf: [512]u8 = undefined;
    const raw = "URGENT: verify your account, send bank details to thief@example.com with key AKIA7f3Qd9zR1mWxP0bLtYuE2v";
    const normalised = buf[0..normalise(raw, &buf)];
    var analysis: evidence.Analysis = .{};
    observe(raw, normalised, 10, 20, &analysis);
    try t.expectEqual(@as(u32, 3), analysis.count);
    for (analysis.items()) |o| {
        try t.expect(o.valid());
        try t.expectEqual(evidence.Calibration.raw, o.calibration);
        try t.expectEqual(@as(i64, 20), o.end_us);
    }
    var nothing: evidence.Analysis = .{};
    const dull = "the quick brown fox jumps over the lazy dog";
    var dull_buf: [128]u8 = undefined;
    observe(dull, dull_buf[0..normalise(dull, &dull_buf)], 0, 0, &nothing);
    try t.expectEqual(@as(u32, 0), nothing.count);
}

test "a card number is found by its checksum, and a long number is not one" {
    // The test numbers every payment network publishes for exactly this.
    try t.expect(cardNumber("4111 1111 1111 1111"));
    try t.expect(cardNumber("pay to 5500-0000-0000-0004 today"));
    try t.expect(cardNumber("378282246310005"));
    // Sixteen digits that fail the checksum are a coincidence.
    try t.expect(!cardNumber("4111 1111 1111 1112"));
    try t.expect(!cardNumber("1234 5678 9012 3456"));
    // Too short, too long, and not digits at all.
    try t.expect(!cardNumber("4111 1111"));
    try t.expect(!cardNumber("41111111111111111111111"));
    try t.expect(!cardNumber("the quick brown fox"));
}

test "the checksum itself rejects what is not a card length" {
    try t.expect(!luhn("411111111111"));
    try t.expect(luhn("4111111111111111"));
    try t.expect(!luhn("4111111111111x11"));
}

test "a document is read from the words it prints on itself" {
    var buf: [256]u8 = undefined;
    const card = "IDENTITY CARD   Nationality British   Date of birth 1990";
    const normalised = buf[0..normalise(card, &buf)];
    try t.expect(identityDocument(normalised, card));
    // One word alone is ordinary prose, not a document.
    const ordinary = "we celebrated her date of birth with a cake";
    var second: [256]u8 = undefined;
    try t.expect(!identityDocument(second[0..normalise(ordinary, &second)], ordinary));
}

test "a machine-readable band is a document whatever language it is in" {
    const mrz = "P<GBRSPECIMEN<<ALEX<<<<<<<<<<<<<<<<<<<<<<<<<";
    var buf: [256]u8 = undefined;
    try t.expect(identityDocument(buf[0..normalise(mrz, &buf)], mrz));
    // Capitals alone are a heading, not a band: the angle brackets are the
    // thing that looks like nothing else.
    const shouting = "THIS IS A VERY LONG HEADING IN CAPITAL LETTERS INDEED";
    var second: [256]u8 = undefined;
    try t.expect(!identityDocument(second[0..normalise(shouting, &second)], shouting));
}

test "a document and a card both land as their own findings" {
    const seen = "PASSPORT  Nationality British  card 4111 1111 1111 1111";
    var buf: [256]u8 = undefined;
    var analysis: evidence.Analysis = .{};
    observe(seen, buf[0..normalise(seen, &buf)], 0, 0, &analysis);
    var document = false;
    var credential_found = false;
    for (analysis.items()) |o| {
        if (o.category == taxonomy.byName("privacy.document").?.id) document = true;
        if (o.category == taxonomy.byName("privacy.credential").?.id) credential_found = true;
    }
    try t.expect(document);
    try t.expect(credential_found);
}
