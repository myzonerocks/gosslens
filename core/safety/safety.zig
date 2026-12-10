//! What the engine can say about content, and how it says it. A category
//! taxonomy that grows without renumbering, an observation that carries its
//! own uncertainty and names the model behind it, and the aggregation that
//! turns a run of frames into one answer. No policy lives here.

pub const taxonomy = @import("taxonomy.zig");
pub const evidence = @import("evidence.zig");
pub const visual = @import("visual.zig");
pub const match = @import("match.zig");
pub const redact = @import("redact.zig");
pub const quality = @import("quality.zig");
pub const change = @import("change.zig");
pub const text = @import("text.zig");
pub const audio = @import("audio.zig");
pub const speech = @import("speech.zig");
pub const calibration = @import("calibration.zig");
pub const prompts = @import("prompts.zig");

pub const version = taxonomy.version;
pub const Category = taxonomy.Category;
pub const Modality = taxonomy.Modality;
pub const Sense = taxonomy.Sense;

pub const Observation = evidence.Observation;
pub const Analysis = evidence.Analysis;
pub const Aggregation = evidence.Aggregation;
pub const Presence = evidence.Presence;
pub const Calibration = evidence.Calibration;
pub const Region = evidence.Region;
pub const Run = evidence.Run;

test {
    _ = taxonomy;
    _ = evidence;
    _ = visual;
    _ = match;
    _ = redact;
    _ = quality;
    _ = change;
    _ = text;
    _ = audio;
    _ = speech;
    _ = calibration;
    _ = prompts;
}
