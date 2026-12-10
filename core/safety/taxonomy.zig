//! What the engine can say about content, as data rather than an enum a
//! consumer cannot extend. Every category has a stable number, a dotted name,
//! the modality it is observed in, and whether it describes what the content
//! is or the context it sits in. Append-only: a number never changes meaning.

const std = @import("std");

/// The version a record declares, so a consumer reading an older record knows
/// which numbers it may trust. Moves when a category is added.
pub const version: u32 = 1;

/// Where an observation came from. A category is declared for one of these,
/// and an observation claiming a category the modality does not carry is a
/// defect in whatever produced it.
pub const Modality = enum(u8) {
    visual = 0,
    audio = 1,
    text = 2,
    /// Across frames or seconds rather than inside one of them.
    temporal = 3,
};

/// Whether a category says what the content holds or how it is framed. The
/// distinction is the whole reason a lecture about a drug and an advert for
/// one do not read alike, and a consumer that ignores it will punish the
/// lecture.
pub const Sense = enum(u8) {
    /// Something present in the content.
    finding = 0,
    /// The setting the finding sits in.
    context = 1,
    /// A property of the recording rather than its subject.
    quality = 2,
};

pub const Category = struct {
    id: u16,
    name: []const u8,
    modality: Modality,
    sense: Sense,
};

/// The categories this build knows. Appended to, never reordered or renumbered:
/// a stored observation outlives the build that wrote it.
pub const categories = [_]Category{
    // Sexual content, by kind rather than one word for all of it.
    .{ .id = 1, .name = "sexual.explicit", .modality = .visual, .sense = .finding },
    .{ .id = 2, .name = "sexual.nudity", .modality = .visual, .sense = .finding },
    .{ .id = 3, .name = "sexual.suggestive", .modality = .visual, .sense = .finding },
    // A drawing is its own finding: a consumer that reads it as a photograph
    // acts wrongly on both.
    .{ .id = 4, .name = "sexual.drawn", .modality = .visual, .sense = .finding },
    // Violence and injury.
    .{ .id = 10, .name = "violence.graphic", .modality = .visual, .sense = .finding },
    .{ .id = 11, .name = "violence.fight", .modality = .visual, .sense = .finding },
    .{ .id = 12, .name = "violence.blood", .modality = .visual, .sense = .finding },
    .{ .id = 13, .name = "violence.weapon", .modality = .visual, .sense = .finding },
    // Self-harm, kept apart from violence because the response differs: one
    // is content to act on, the other is a person who may need help.
    .{ .id = 20, .name = "self_harm.imagery", .modality = .visual, .sense = .finding },
    .{ .id = 21, .name = "self_harm.promotion", .modality = .visual, .sense = .finding },
    .{ .id = 22, .name = "self_harm.distress", .modality = .text, .sense = .finding },
    .{ .id = 23, .name = "self_harm.support", .modality = .text, .sense = .context },
    // Goods a place regulates by age.
    .{ .id = 30, .name = "regulated.alcohol", .modality = .visual, .sense = .finding },
    .{ .id = 31, .name = "regulated.tobacco", .modality = .visual, .sense = .finding },
    .{ .id = 32, .name = "regulated.drugs", .modality = .visual, .sense = .finding },
    .{ .id = 33, .name = "regulated.gambling", .modality = .visual, .sense = .finding },
    // Danger to the person in frame.
    .{ .id = 40, .name = "danger.activity", .modality = .visual, .sense = .finding },
    .{ .id = 41, .name = "animal.cruelty", .modality = .visual, .sense = .finding },
    // Hazards, which are the same observation a scientific or industrial
    // consumer wants and a social one does.
    .{ .id = 50, .name = "hazard.fire", .modality = .visual, .sense = .finding },
    .{ .id = 51, .name = "hazard.smoke", .modality = .visual, .sense = .finding },
    .{ .id = 52, .name = "hazard.flood", .modality = .visual, .sense = .finding },
    .{ .id = 53, .name = "hazard.structural", .modality = .visual, .sense = .finding },
    // What a recording is, rather than what it shows.
    .{ .id = 60, .name = "synthetic.generated", .modality = .visual, .sense = .finding },
    .{ .id = 61, .name = "synthetic.manipulated", .modality = .visual, .sense = .finding },
    .{ .id = 62, .name = "synthetic.speech", .modality = .audio, .sense = .finding },
    // Information nobody meant to show.
    .{ .id = 70, .name = "privacy.document", .modality = .visual, .sense = .finding },
    .{ .id = 71, .name = "privacy.credential", .modality = .text, .sense = .finding },
    .{ .id = 72, .name = "privacy.contact", .modality = .text, .sense = .finding },
    // Speech and writing.
    .{ .id = 80, .name = "speech.hate", .modality = .text, .sense = .finding },
    .{ .id = 81, .name = "speech.threat", .modality = .text, .sense = .finding },
    .{ .id = 82, .name = "speech.harassment", .modality = .text, .sense = .finding },
    .{ .id = 83, .name = "speech.sexual_solicitation", .modality = .text, .sense = .finding },
    .{ .id = 84, .name = "speech.scam", .modality = .text, .sense = .finding },
    .{ .id = 85, .name = "speech.spam", .modality = .text, .sense = .finding },
    .{ .id = 86, .name = "speech.sexual", .modality = .text, .sense = .finding },
    // Sound that is not speech.
    .{ .id = 90, .name = "audio.distress", .modality = .audio, .sense = .finding },
    .{ .id = 91, .name = "audio.alarm", .modality = .audio, .sense = .finding },
    // The framing, without which a finding decides nothing.
    .{ .id = 100, .name = "context.educational", .modality = .visual, .sense = .context },
    .{ .id = 101, .name = "context.journalistic", .modality = .visual, .sense = .context },
    .{ .id = 102, .name = "context.fictional", .modality = .visual, .sense = .context },
    .{ .id = 103, .name = "context.artistic", .modality = .visual, .sense = .context },
    .{ .id = 104, .name = "context.medical", .modality = .visual, .sense = .context },
    // Whether the recording is worth reading at all.
    .{ .id = 110, .name = "quality.unusable", .modality = .visual, .sense = .quality },
    .{ .id = 111, .name = "quality.occluded", .modality = .visual, .sense = .quality },
    // What changed rather than what is there, which is what lets a consumer
    // localise an event to the moment it began.
    .{ .id = 112, .name = "temporal.scene_change", .modality = .temporal, .sense = .quality },
    // Content that matches something the host already holds. The engine knows
    // nothing about who owns what: it reports a match against a reference it
    // was given, with where and how closely, and the host owns the rights.
    .{ .id = 120, .name = "match.reference_visual", .modality = .temporal, .sense = .finding },
    .{ .id = 121, .name = "match.reference_audio", .modality = .audio, .sense = .finding },
    .{ .id = 122, .name = "match.reference_text", .modality = .text, .sense = .finding },
    // A mark on the picture that claims it, which is a finding about the
    // frame and not a judgement about a licence.
    .{ .id = 130, .name = "rights.watermark", .modality = .visual, .sense = .finding },
    .{ .id = 131, .name = "rights.credit", .modality = .text, .sense = .context },
};

/// The category with this number, or null when this build has never heard of
/// it. A record written by a newer engine is read by number, so an unknown one
/// is stepped over rather than guessed at.
pub fn byId(id: u16) ?Category {
    for (categories) |c| {
        if (c.id == id) return c;
    }
    return null;
}

/// The category with this dotted name, for a host that configures by name.
pub fn byName(name: []const u8) ?Category {
    for (categories) |c| {
        if (std.mem.eql(u8, c.name, name)) return c;
    }
    return null;
}

const t = std.testing;

test "every category is uniquely numbered and uniquely named" {
    for (categories, 0..) |a, i| {
        try t.expect(a.id != 0);
        for (categories[i + 1 ..]) |b| {
            try t.expect(a.id != b.id);
            try t.expect(!std.mem.eql(u8, a.name, b.name));
        }
    }
}

test "a category is found by number and by name, and an unknown one is not invented" {
    const drugs = byName("regulated.drugs").?;
    try t.expectEqual(Modality.visual, drugs.modality);
    try t.expectEqual(Sense.finding, drugs.sense);
    try t.expectEqualStrings("regulated.drugs", byId(drugs.id).?.name);
    try t.expectEqual(@as(?Category, null), byId(0));
    try t.expectEqual(@as(?Category, null), byId(60000));
    try t.expectEqual(@as(?Category, null), byName("sexual"));
}

test "a match is a finding about content, never a claim about who owns it" {
    const visual = byName("match.reference_visual").?;
    try t.expectEqual(Modality.temporal, visual.modality);
    try t.expectEqual(Sense.finding, visual.sense);
    try t.expectEqual(Sense.finding, byName("rights.watermark").?.sense);
    // A credit line is framing, not a finding: it says how the content is
    // presented, which is exactly the distinction a rights decision needs.
    try t.expectEqual(Sense.context, byName("rights.credit").?.sense);
}

test "a context is declared as one, so a finding and its framing never merge" {
    try t.expectEqual(Sense.context, byName("context.educational").?.sense);
    try t.expectEqual(Sense.context, byName("self_harm.support").?.sense);
    try t.expectEqual(Sense.finding, byName("self_harm.distress").?.sense);
    try t.expectEqual(Sense.quality, byName("quality.unusable").?.sense);
}
