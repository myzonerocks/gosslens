//! The automatic-edit module root. Media and music are measured, a template
//! says how a cut is paced, and the planner turns the three into an ordered
//! list of cuts on the beat. Every part is deterministic and model-free; the
//! quality, focus and feel a model can sharpen arrive as inputs.

pub const beat = @import("beat.zig");
pub const shot = @import("shot.zig");
pub const vibe = @import("vibe.zig");
pub const template = @import("template.zig");
pub const plan = @import("plan.zig");
pub const caption = @import("caption.zig");
pub const listen = @import("listen.zig");
pub const rational = @import("rational.zig");
pub const otio = @import("otio.zig");
pub const transition = @import("transition.zig");
pub const project = @import("project.zig");
pub const evaluate = @import("evaluate.zig");
pub const timed_text = @import("timed_text.zig");
pub const export_plan = @import("export_plan.zig");
pub const schedule = @import("schedule.zig");
pub const gl_transition = @import("gl_transition.zig");

pub const Grid = beat.Grid;
pub const Shot = shot.Shot;
pub const Splitter = shot.Splitter;
pub const Vibe = vibe.Vibe;
pub const Template = template.Template;
pub const TransitionDescriptor = transition.Descriptor;
pub const PhotoMotion = template.PhotoMotion;
pub const Item = plan.Item;
pub const ItemKind = plan.ItemKind;
pub const Sound = plan.Sound;
pub const Cut = plan.Cut;
pub const Plan = plan.Plan;
pub const Heard = caption.Heard;
pub const Span = caption.Span;

test {
    _ = beat;
    _ = shot;
    _ = vibe;
    _ = template;
    _ = caption;
    _ = listen;
    _ = rational;
    _ = otio;
    _ = transition;
    _ = project;
    _ = evaluate;
    _ = timed_text;
    _ = export_plan;
    _ = schedule;
    _ = gl_transition;
    _ = plan;
}
