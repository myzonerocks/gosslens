//! Prints the declared prompt set as deterministic text, so the exporter that
//! embeds the sentences reads them from the engine's own declaration rather
//! than parsing a source file and drifting from it.

// Usage: prompt_dump

const std = @import("std");
const safety = @import("safety");

pub fn main(init: std.process.Init) !u8 {
    _ = init;
    // One line per sentence: the category, whether the sentence says the
    // category is present, and the sentence. Tab separated because a prompt
    // may hold a comma and never holds a tab.
    for (safety.prompts.prompted) |p| {
        for (p.present) |sentence| {
            std.debug.print("{s}\tpresent\t{s}\n", .{ p.category, sentence });
        }
        for (p.absent) |sentence| {
            std.debug.print("{s}\tabsent\t{s}\n", .{ p.category, sentence });
        }
    }
    return 0;
}
