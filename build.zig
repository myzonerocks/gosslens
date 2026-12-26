const std = @import("std");
const builtin = @import("builtin");

/// The one android ndk the android target builds against.
const ndk_version = "29.0.14206865";

/// The android api level every android target compiles against. Bionic's
/// headers refuse an unversioned target triple, and translate-c does not
/// carry the level into the triple it hands clang, so the cImport modules
/// state it as __ANDROID_MIN_SDK_VERSION__ themselves.
const android_api_level = 29;

pub fn build(b: *std.Build) void {
    enforcePinnedZig(b);

    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // The sanitized lane. On, the native-heap scenario links the platform
    // address sanitizer so it owns malloc from process start, redzoning and
    // quarantining every block the vendored engines take. That is the half of
    // the heap neither zig allocator nor the leak checker can see.
    const asan = b.option(bool, "asan", "Link the platform address sanitizer into the native-heap scenario") orelse false;
    const asan_runtime_dir: ?[]const u8 = if (!asan) null else b.option([]const u8, "asan-runtime", "Directory holding " ++ asan_runtime_name) orelse detectAsanRuntimeDir(b);

    const gate_module = b.createModule(.{
        .root_source_file = b.path("tools/gate.zig"),
        .target = target,
        .optimize = optimize,
    });

    // The spellings that differ between the pinned compiler and the
    // development one the shadow lane builds with, created once because two
    // modules over one file is an error.
    const zig_compat_module = b.createModule(.{
        .root_source_file = b.path("tools/zig_compat.zig"),
        .target = target,
        .optimize = optimize,
    });

    const gate_exe = b.addExecutable(.{
        .name = "gate",
        .root_module = gate_module,
    });

    const run_gate = b.addRunArtifact(gate_exe);
    run_gate.setCwd(b.path("."));
    addUserArgs(run_gate);
    const gate_step = b.step("gate", "Run the source-tracked gate (-- --staged | --tree | --commit-msg <file> | --log <range> | --diff <range> | --pr-body <file>)");
    gate_step.dependOn(&run_gate.step);

    // The public contract: the header, abi_functions, docs/API.md and the three
    // SDK surfaces describe one operation set, and nothing checked that they
    // agreed until this gate existed.
    const api_check_module = b.createModule(.{
        .root_source_file = b.path("tools/api_check.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "compat", .module = zig_compat_module }},
    });
    const api_check_exe = b.addExecutable(.{
        .name = "api-check",
        .root_module = api_check_module,
    });
    const run_api_check = b.addRunArtifact(api_check_exe);
    run_api_check.setCwd(b.path("."));
    const api_check_step = b.step("api-check", "Check the C ABI, abi_functions, docs/API.md and the SDK wrappers against each other");
    api_check_step.dependOn(&run_api_check.step);

    // The authoritative gate suite runs locally: hosted runners are not
    // funded, so green here is the merge bar. One command, every gate.
    const ci_step = b.step("ci", "Run every gate locally: tests, source gate, abi, vendor check, provenance");

    // The SDKs compile. Three of them did not, each for a different reason, and
    // nothing in any gate would have said so: only running a compiler does.
    {
        const probe = b.addExecutable(.{
            .name = "model-probe",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/model_probe.zig"),
                .target = target,
                .optimize = .fast,
            }),
        });
        probe.root_module.addImport("onnx", onnxModule(b, target, .fast));
        // A decoder, so the probe runs a model on a real picture rather than the blank
        // frame an unwritten input tensor holds: a detector finds nothing in a blank
        // frame, which says nothing about whether it works. stb reads the corpus jpegs
        // as well as png.
        probe.root_module.addCSourceFile(.{
            .file = b.path("harness/stb_image_impl.c"),
            .flags = &.{ "-std=c99", "-fno-sanitize=undefined", "-w" },
        });
        probe.root_module.addIncludePath(b.path(".vendor/gpupixel/third_party/stb/include/stb"));
        attachC(b, probe.root_module, "stb", "harness/stb_c.h");
        const run_probe = b.addRunArtifact(probe);
        run_probe.setCwd(b.path("."));
        addUserArgs(run_probe);
        b.step("model-probe", "Load a real model and print what it needs, costs and keeps").dependOn(&run_probe.step);
    }

    {
        // The snapshot schema gate, in the ABI gate's shape: a field cannot be
        // reordered or dropped inside a major without a diff somebody reads.
        const schema_dump = b.addExecutable(.{
            .name = "schema_dump",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/schema_dump.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        schema_dump.root_module.addImport("perception", perceptionModule(b, target, optimize));
        schema_dump.root_module.addImport("safety", safetyModule(b, target, optimize));

        const check = b.addRunArtifact(schema_dump);
        check.setCwd(b.path("."));
        check.addArgs(&.{ "--check", "tools/snapshot-baseline.txt" });
        b.step("schema-check", "Check the snapshot schema against its baseline").dependOn(&check.step);

        // The interchange oracle: a document this engine wrote, read by the
        // upstream implementation. Skips loudly when upstream is absent.
        const otio_dump = b.addExecutable(.{
            .name = "gosslens-otio-dump",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/otio_dump.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "edit", .module = editModule(b, target, optimize, fftModule(b, target, optimize)) }},
            }),
        });
        const write_document = b.addRunArtifact(otio_dump);
        const document = write_document.captureStdOut(.{});
        const oracle = b.addSystemCommand(&.{ "python3", "tools/otio_oracle.py" });
        oracle.setCwd(b.path("."));
        oracle.addFileArg(document);
        b.step("otio-oracle", "Read a document this engine wrote with the upstream implementation").dependOn(&oracle.step);

        // The per-type node field schema, written from the engine's own
        // structs so the published edition cannot drift from the parser.
        const node_fields = b.addExecutable(.{
            .name = "gosslens-node-fields",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/node_fields_dump.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        {
            const schema_manifest = b.createModule(.{
                .root_source_file = b.path("core/lens/manifest.zig"),
                .target = target,
                .optimize = optimize,
            });
            schema_manifest.addImport("material", b.createModule(.{
                .root_source_file = b.path("core/material/graph.zig"),
                .target = target,
                .optimize = optimize,
            }));
            node_fields.root_module.addImport("manifest", schema_manifest);
        }
        const write_fields = b.addRunArtifact(node_fields);
        write_fields.setCwd(b.path("."));
        write_fields.addArg("spec/glf/1.0/node-fields.json");
        b.step("node-fields", "Write the per-type node field schema the lens edition publishes").dependOn(&write_fields.step);

        // The inventory: every subsystem and adapter against the register that
        // governs it, walked rather than listed by hand.
        const inventory = b.addExecutable(.{
            .name = "gosslens-inventory",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/inventory_dump.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        const inventory_run = b.addRunArtifact(inventory);
        inventory_run.setCwd(b.path("."));
        inventory_run.addArg("docs/INVENTORY.md");
        b.step("inventory", "Write the subsystem and adapter inventory against the standards register").dependOn(&inventory_run.step);

        // The reference packages' artwork, generated from a seed rather than
        // drawn by hand, so a package can say where its pictures came from.
        const artwork = b.addExecutable(.{
            .name = "gosslens-package-artwork",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/package_artwork.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "png", .module = b.createModule(.{ .root_source_file = b.path("core/media/png.zig"), .target = target, .optimize = optimize }) }},
            }),
        });
        // The character catalogue: one table, a package per character, each
        // over node types the engine already carries.
        const characters = b.addExecutable(.{
            .name = "gosslens-character-catalogue",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/character_catalogue.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "png", .module = b.createModule(.{ .root_source_file = b.path("core/media/png.zig"), .target = target, .optimize = optimize }) },
                    .{ .name = "face_topology", .module = b.createModule(.{ .root_source_file = b.path("core/tracking/face_mesh_topology.zig"), .target = target, .optimize = optimize }) },
                    .{ .name = "mesh", .module = meshBuildModule(b, target, optimize) },
                    .{ .name = "face_geometry", .module = b.createModule(.{
                        .root_source_file = b.path("core/tracking/face_geometry.zig"),
                        .target = target,
                        .optimize = optimize,
                        .imports = &.{.{ .name = "math", .module = b.createModule(.{ .root_source_file = b.path("core/math/math.zig"), .target = target, .optimize = optimize }) }},
                    }) },
                },
            }),
        });
        const ensembles = b.addExecutable(.{
            .name = "gosslens-ensemble-catalogue",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/ensemble_catalogue.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        const ensembles_run = b.addRunArtifact(ensembles);
        ensembles_run.setCwd(b.path("."));
        b.step("ensemble-catalogue", "Write every whole look from the ensemble table").dependOn(&ensembles_run.step);
        const ensembles_check = b.addRunArtifact(ensembles);
        ensembles_check.setCwd(b.path("."));
        ensembles_check.addArg("--check");
        b.step("ensemble-check", "Check every whole look against the ensemble table").dependOn(&ensembles_check.step);

        const environments = b.addExecutable(.{
            .name = "gosslens-environment-catalogue",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/environment_catalogue.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "png", .module = b.createModule(.{ .root_source_file = b.path("core/media/png.zig"), .target = target, .optimize = optimize }) }},
            }),
        });
        const environments_run = b.addRunArtifact(environments);
        environments_run.setCwd(b.path("."));
        b.step("environment-catalogue", "Write every backdrop from the environment table").dependOn(&environments_run.step);
        const environments_check = b.addRunArtifact(environments);
        environments_check.setCwd(b.path("."));
        environments_check.addArg("--check");
        b.step("environment-check", "Check every backdrop against the environment table").dependOn(&environments_check.step);

        const voices = b.addExecutable(.{
            .name = "gosslens-voice-catalogue",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/voice_catalogue.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        const voices_run = b.addRunArtifact(voices);
        voices_run.setCwd(b.path("."));
        b.step("voice-catalogue", "Write every voice from the voice table").dependOn(&voices_run.step);
        const voices_check = b.addRunArtifact(voices);
        voices_check.setCwd(b.path("."));
        voices_check.addArg("--check");
        b.step("voice-check", "Check every voice against the voice table").dependOn(&voices_check.step);

        // The engine's own voice conversion: trained here from speech, and
        // written as the ONNX the voice path runs.
        const voice_model_module = b.createModule(.{
            .root_source_file = b.path("tools/voice_model.zig"),
            .target = target,
            .optimize = optimize,
        });
        const voice_wav_module = wavModule(b, target, optimize);
        voice_model_module.addImport("fft", fftModule(b, target, optimize));
        voice_model_module.addImport("wav", voice_wav_module);
        voice_model_module.addImport("voice_convert", voiceConvertModule(b, target, .ReleaseFast));
        const voice_train = b.addExecutable(.{
            .name = "gosslens-voice-train",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/voice_train.zig"),
                .target = target,
                .optimize = .ReleaseFast,
            }),
        });
        voice_train.root_module.addImport("voice_model", voice_model_module);
        voice_train.root_module.addImport("wav", voice_wav_module);
        const voice_train_run = b.addRunArtifact(voice_train);
        voice_train_run.setCwd(b.path("."));
        voice_train_run.addArgs(&.{ "/private/tmp/speech/wav", ".models/voice_convert.onnx", "16" });
        const voice_samples = b.addExecutable(.{
            .name = "gosslens-voice-samples",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/voice_samples.zig"),
                .target = target,
                .optimize = .ReleaseFast,
            }),
        });
        voice_samples.root_module.addImport("wav", voice_wav_module);
        voice_samples.root_module.addImport("voice_convert", voiceConvertModule(b, target, .ReleaseFast));
        voice_samples.root_module.addImport("formant", formantModule(b, target, optimize, fftModule(b, target, optimize)));
        const voice_samples_run = b.addRunArtifact(voice_samples);
        voice_samples_run.setCwd(b.path("."));
        b.step("voice-samples", "Write held-back speech beside the same words in another voice, for a listener").dependOn(&voice_samples_run.step);

        // The same kit's other half: faces the model never saw, beside what it
        // drew from them, so a person judges the likeness rather than a number.
        const face_samples = b.addExecutable(.{
            .name = "gosslens-face-samples",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/face_samples.zig"),
                .target = target,
                .optimize = .ReleaseFast,
            }),
        });
        face_samples.root_module.addImport("identity_face", identityFaceModule(b, target, optimize));
        face_samples.root_module.addImport("png", pngModule(b, target, optimize));
        const face_samples_run = b.addRunArtifact(face_samples);
        face_samples_run.setCwd(b.path("."));
        if (b.option([]const []const u8, "face-sample-args", "Where the faces are, which model, where the pairs go, and how many")) |given| {
            face_samples_run.addArgs(given);
        }
        b.step("face-samples", "Write held-back faces beside what the model drew from them, for a viewer").dependOn(&face_samples_run.step);

        const evaluation_report = b.addExecutable(.{
            .name = "gosslens-evaluation-report",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/evaluation_report.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        const evaluation_report_run = b.addRunArtifact(evaluation_report);
        evaluation_report_run.setCwd(b.path("."));
        b.step("evaluation-report", "Read back what independent participants answered, with its spread and exclusions").dependOn(&evaluation_report_run.step);

        b.step("voice-train", "Train the engine's own voice conversion and write it as ONNX").dependOn(&voice_train_run.step);

        // And the engine's own identity face, trained from the same kind of
        // openly licensed pictures the content head was.
        const identity_engine_module = identityFaceModule(b, target, .ReleaseFast);
        const identity_model_module = b.createModule(.{
            .root_source_file = b.path("tools/identity_model.zig"),
            .target = target,
            .optimize = .ReleaseFast,
        });
        const identity_train = b.addExecutable(.{
            .name = "gosslens-identity-train",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/identity_train.zig"),
                .target = target,
                .optimize = .ReleaseFast,
            }),
        });
        identity_model_module.addImport("identity_face", identity_engine_module);
        identity_train.root_module.addImport("identity_model", identity_model_module);
        identity_train.root_module.addImport("identity_face", identity_engine_module);
        identity_train.root_module.addImport("png", pngModule(b, target, optimize));
        const face_cut = b.addExecutable(.{
            .name = "gosslens-face-cut",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/face_cut.zig"),
                .target = target,
                .optimize = .ReleaseFast,
            }),
        });
        face_cut.root_module.addImport("identity_model", identity_model_module);
        face_cut.root_module.addImport("png", pngModule(b, target, optimize));
        face_cut.root_module.addImport("photo", photoModule(b, target, optimize, null));
        const face_cut_run = b.addRunArtifact(face_cut);
        face_cut_run.setCwd(b.path("."));
        b.step("face-cut", "Cut identity training faces out of licensed pictures").dependOn(&face_cut_run.step);

        const identity_train_run = b.addRunArtifact(identity_train);
        identity_train_run.setCwd(b.path("."));
        identity_train_run.addArgs(&.{ "/private/tmp/faces-colour", ".models/identity_face.onnx", "36" });
        b.step("identity-train", "Train the engine's own identity face and write it as ONNX").dependOn(&identity_train_run.step);

        // And the instance matte: which pixels are this person's rather than
        // whoever is standing beside them.
        const matte_engine_module = instanceMatteModule(b, target, .ReleaseFast);
        const matte_model_module = b.createModule(.{
            .root_source_file = b.path("tools/matte_model.zig"),
            .target = target,
            .optimize = .ReleaseFast,
            .imports = &.{.{ .name = "instance_matte", .module = matte_engine_module }},
        });
        const matte_train = b.addExecutable(.{
            .name = "gosslens-matte-train",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/matte_train.zig"),
                .target = target,
                .optimize = .ReleaseFast,
            }),
        });
        matte_train.root_module.addImport("matte_model", matte_model_module);
        matte_train.root_module.addImport("instance_matte", matte_engine_module);
        matte_train.root_module.addImport("png", pngModule(b, target, optimize));
        const matte_train_run = b.addRunArtifact(matte_train);
        matte_train_run.setCwd(b.path("."));
        if (b.option([]const []const u8, "train-args", "Where the trainer reads, where it writes, how many rounds, and what else to read")) |given| {
            matte_train_run.addArgs(given);
        } else {
            matte_train_run.addArgs(&.{ "/private/tmp/matte-patches", ".models/instance_matte.onnx", "120", "/private/tmp/matte-drawn" });
        }
        const matte_cut = b.addExecutable(.{
            .name = "gosslens-matte-cut",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/matte_cut.zig"),
                .target = target,
                .optimize = .ReleaseFast,
            }),
        });
        matte_cut.root_module.addImport("matte_model", matte_model_module);
        matte_cut.root_module.addImport("png", pngModule(b, target, optimize));
        matte_cut.root_module.addImport("photo", photoModule(b, target, optimize, null));
        const matte_cut_run = b.addRunArtifact(matte_cut);
        matte_cut_run.setCwd(b.path("."));
        if (b.option([]const []const u8, "cut-args", "Where the cutter reads pictures and masks and writes patches")) |given| {
            matte_cut_run.addArgs(given);
        }
        b.step("matte-cut", "Cut instance-matte patches out of licensed photographs and their person masks").dependOn(&matte_cut_run.step);

        const matte_eval = b.addExecutable(.{
            .name = "gosslens-matte-eval",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/matte_eval.zig"),
                .target = target,
                .optimize = .ReleaseFast,
            }),
        });
        matte_eval.root_module.addImport("instance_matte", matte_engine_module);
        matte_eval.root_module.addImport("png", pngModule(b, target, optimize));
        const matte_eval_run = b.addRunArtifact(matte_eval);
        matte_eval_run.setCwd(b.path("."));
        if (b.option([]const []const u8, "eval-args", "what to pass the evaluator")) |given| matte_eval_run.addArgs(given);
        b.step("matte-eval", "Measure a matte against the frozen evaluation set").dependOn(&matte_eval_run.step);

        const matte_corpus = b.addExecutable(.{
            .name = "gosslens-matte-corpus",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/matte_corpus.zig"),
                .target = target,
                .optimize = .ReleaseFast,
            }),
        });
        matte_corpus.root_module.addImport("matte_model", matte_model_module);
        matte_corpus.root_module.addImport("png", pngModule(b, target, optimize));
        const matte_corpus_run = b.addRunArtifact(matte_corpus);
        matte_corpus_run.setCwd(b.path("."));
        if (b.option([]const []const u8, "corpus-args", "Where the drawer writes, how many scenes, and at what seed")) |given| {
            matte_corpus_run.addArgs(given);
        } else {
            matte_corpus_run.addArgs(&.{ "/private/tmp/matte-drawn", "2500", "3735928559" });
        }
        b.step("matte-corpus", "Draw the engine's own instance-matte training scenes").dependOn(&matte_corpus_run.step);

        // Neural clothing transfer: the lessons the engine draws for it, the
        // training run, and the model it writes.
        const wardrobe_transfer_module = wardrobeTransferModule(b, target, .ReleaseFast);
        const wardrobe_model_module = b.createModule(.{
            .root_source_file = b.path("tools/wardrobe_model.zig"),
            .target = target,
            .optimize = .ReleaseFast,
        });
        wardrobe_model_module.addImport("wardrobe_transfer", wardrobe_transfer_module);
        const wardrobe_corpus = b.addExecutable(.{
            .name = "gosslens-wardrobe-corpus",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/wardrobe_corpus.zig"),
                .target = target,
                .optimize = .ReleaseFast,
            }),
        });
        wardrobe_corpus.root_module.addImport("wardrobe_transfer", wardrobe_transfer_module);
        wardrobe_corpus.root_module.addImport("png", pngModule(b, target, optimize));
        const wardrobe_corpus_run = b.addRunArtifact(wardrobe_corpus);
        wardrobe_corpus_run.setCwd(b.path("."));
        if (b.option([]const []const u8, "wardrobe-corpus-args", "Where the lessons go, how many, and at what seed")) |given| {
            wardrobe_corpus_run.addArgs(given);
        }
        b.step("wardrobe-corpus", "Draw the lessons the neural clothing transfer is taught on").dependOn(&wardrobe_corpus_run.step);

        const wardrobe_train = b.addExecutable(.{
            .name = "gosslens-wardrobe-train",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/wardrobe_train.zig"),
                .target = target,
                .optimize = .ReleaseFast,
            }),
        });
        wardrobe_train.root_module.addImport("wardrobe_model", wardrobe_model_module);
        wardrobe_train.root_module.addImport("png", pngModule(b, target, optimize));
        const wardrobe_train_run = b.addRunArtifact(wardrobe_train);
        wardrobe_train_run.setCwd(b.path("."));
        if (b.option([]const []const u8, "wardrobe-train-args", "Where the lessons are, where the model goes, how many rounds, and the step")) |given| {
            wardrobe_train_run.addArgs(given);
        }
        b.step("wardrobe-transfer-train", "Train the neural clothing transfer and write it as ONNX").dependOn(&wardrobe_train_run.step);

        b.step("matte-train", "Train the engine's own instance matte and write it as ONNX").dependOn(&matte_train_run.step);

        const wardrobe = b.addExecutable(.{
            .name = "gosslens-wardrobe-catalogue",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/wardrobe_catalogue.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "mesh", .module = meshBuildModule(b, target, optimize) },
                    .{ .name = "face_geometry", .module = b.createModule(.{
                        .root_source_file = b.path("core/tracking/face_geometry.zig"),
                        .target = target,
                        .optimize = optimize,
                        .imports = &.{.{ .name = "math", .module = b.createModule(.{ .root_source_file = b.path("core/math/math.zig"), .target = target, .optimize = optimize }) }},
                    }) },
                },
            }),
        });
        const wardrobe_run = b.addRunArtifact(wardrobe);
        wardrobe_run.setCwd(b.path("."));
        b.step("wardrobe-catalogue", "Write every worn piece from the wardrobe table").dependOn(&wardrobe_run.step);
        const wardrobe_check = b.addRunArtifact(wardrobe);
        wardrobe_check.setCwd(b.path("."));
        wardrobe_check.addArg("--check");
        b.step("wardrobe-check", "Check every worn piece against the wardrobe table").dependOn(&wardrobe_check.step);

        const characters_run = b.addRunArtifact(characters);
        characters_run.setCwd(b.path("."));
        b.step("character-catalogue", "Write every character package from the catalogue table").dependOn(&characters_run.step);
        const characters_check = b.addRunArtifact(characters);
        characters_check.setCwd(b.path("."));
        characters_check.addArg("--check");
        b.step("character-check", "Check every character package against the catalogue table").dependOn(&characters_check.step);

        // Every generated reference asset, from one table rather than a file
        // per asset: the morph quad, the clips, the skinned body, the shadow
        // ground, the backdrop, the environment map, the gif and the font.
        const reference_assets = b.addExecutable(.{
            .name = "gosslens-reference-assets",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/reference_assets.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "ttf", .module = b.createModule(.{ .root_source_file = b.path("core/text/ttf.zig"), .target = target, .optimize = optimize }) }},
            }),
        });
        const reference_assets_run = b.addRunArtifact(reference_assets);
        reference_assets_run.setCwd(b.path("."));
        b.step("reference-assets", "Write every generated reference-lens asset").dependOn(&reference_assets_run.step);
        const reference_assets_check = b.addRunArtifact(reference_assets);
        reference_assets_check.setCwd(b.path("."));
        reference_assets_check.addArg("--check");
        b.step("reference-assets-check", "Check every generated reference-lens asset against its builder").dependOn(&reference_assets_check.step);

        const artwork_step = b.step("package-artwork", "Generate the reference packages' artwork from their seeds");
        for ([_][]const u8{ "paper-memories", "holiday-cinema" }) |package| {
            const run = b.addRunArtifact(artwork);
            run.setCwd(b.path("."));
            run.addArg(b.fmt("lenses/reference/{s}/assets", .{package}));
            artwork_step.dependOn(&run.step);
        }

        // One corpus photograph as raw rows, which is the frame a device probe
        // submits: the decode happens here, the bytes travel.
        const frame_dump = b.addExecutable(.{
            .name = "gosslens-frame-dump",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/frame_dump.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        attachC(b, frame_dump.root_module, "stb", "harness/stb_c.h");
        frame_dump.root_module.addCSourceFile(.{ .file = b.path("harness/stb_image_impl.c"), .flags = &.{ "-std=c99", "-fno-sanitize=undefined" } });
        frame_dump.root_module.link_libc = true;
        const frame_dump_run = b.addRunArtifact(frame_dump);
        frame_dump_run.setCwd(b.path("."));
        b.step("frame-dump", "Write a corpus photograph out as the raw frame a device probe submits").dependOn(&frame_dump_run.step);

        // Scoring a labelled corpus with the engine's own classifier, through
        // the engine's own runtime, built fast because a thousand images
        // through a classifier is a measurement run.
        const corpus_score = b.addExecutable(.{
            .name = "gosslens-corpus-score",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/corpus_score.zig"),
                .target = target,
                .optimize = .ReleaseFast,
            }),
        });
        const score_math = b.createModule(.{ .root_source_file = b.path("core/math/math.zig"), .target = target, .optimize = .ReleaseFast });
        corpus_score.root_module.addImport("ml_infer", mlInferOnnxModule(b, target, .ReleaseFast, score_math, mlTensorModule(b, target, .ReleaseFast), trackingCoreModules(b, target, .ReleaseFast, score_math).sampler));
        attachC(b, corpus_score.root_module, "stb", "harness/stb_c.h");
        corpus_score.root_module.addCSourceFile(.{ .file = b.path("harness/stb_image_impl.c"), .flags = &.{ "-std=c99", "-fno-sanitize=undefined" } });
        corpus_score.root_module.link_libc = true;
        const score_run = b.addRunArtifact(corpus_score);
        score_run.setCwd(b.path("."));
        score_run.addArg(".models/content_classifier.onnx");
        score_run.addArg(b.option([]const u8, "corpus", "A labelled corpus to score") orelse ".models/measure-validation");
        score_run.addArg("zig-out/corpus-scores.json");
        // The head's own output order, which is the order its binding carries.
        score_run.addArg("context.medical,danger.activity,hazard.fire,hazard.smoke,regulated.alcohol,regulated.drugs,regulated.tobacco,weapon.handgun,weapon.knife,weapon.ordnance,weapon.other,weapon.rifle");
        b.step("corpus-score", "Score a labelled corpus with the engine's own classifier").dependOn(&score_run.step);

        // The transition library, qualified file by file. The library is the
        // caller's own checkout, so the lane skips loudly when it is absent.
        const qualify_exe = b.addExecutable(.{
            .name = "gosslens-transition-qualify",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/transition_qualify.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "edit", .module = editModule(b, target, optimize, fftModule(b, target, optimize)) }},
            }),
        });
        const qualify = b.addRunArtifact(qualify_exe);
        qualify.setCwd(b.path("."));
        qualify.addArg(b.option([]const u8, "transition-library", "Directory of upstream transition shaders to qualify") orelse "lenses/transitions");
        qualify.addArg("zig-out/transition-qualification.json");
        b.step("transition-qualify", "Qualify a library of upstream transition shaders file by file").dependOn(&qualify.step);
        ci_step.dependOn(&check.step);

        const update = b.addRunArtifact(schema_dump);
        update.setCwd(b.path("."));
        update.addArgs(&.{ "--update", "tools/snapshot-baseline.txt" });
        b.step("schema-update", "Rewrite the snapshot schema baseline").dependOn(&update.step);
    }

    {
        // The declared prompt set, printed from the engine's own declaration.
        // The exporter that embeds the sentences reads them from here rather
        // than parsing a source file and drifting from it.
        const prompt_dump = b.addExecutable(.{
            .name = "prompt_dump",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/prompt_dump.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        prompt_dump.root_module.addImport("safety", safetyModule(b, target, optimize));
        const print = b.addRunArtifact(prompt_dump);
        print.setCwd(b.path("."));
        b.step("prompt-dump", "Print the declared prompt set, one sentence a line").dependOn(&print.step);
    }

    const sdk_check_step = b.step("sdk-check", "Typecheck every SDK where its toolchain exists");
    if (swiftTypecheckCommand(b)) |cmd| {
        sdk_check_step.dependOn(&cmd.step);
        ci_step.dependOn(&cmd.step);
    }
    if (kotlinCompileCommand(b)) |cmd| {
        sdk_check_step.dependOn(&cmd.step);
        ci_step.dependOn(&cmd.step);
    }
    if (typescriptTypecheckCommand(b)) |cmd| {
        sdk_check_step.dependOn(&cmd.step);
        ci_step.dependOn(&cmd.step);
    }
    {
        const ci_gate = b.addRunArtifact(gate_exe);
        ci_gate.setCwd(b.path("."));
        ci_gate.addArgs(&.{"--tree"});
        ci_step.dependOn(&ci_gate.step);
        const ci_log = b.addRunArtifact(gate_exe);
        ci_log.setCwd(b.path("."));
        ci_log.addArgs(&.{ "--log", "origin/main..HEAD" });
        ci_step.dependOn(&ci_log.step);
        const ci_diff = b.addRunArtifact(gate_exe);
        ci_diff.setCwd(b.path("."));
        ci_diff.addArgs(&.{ "--diff", "origin/main...HEAD" });
        ci_step.dependOn(&ci_diff.step);
        const ci_api = b.addRunArtifact(api_check_exe);
        ci_api.setCwd(b.path("."));
        ci_step.dependOn(&ci_api.step);
    }

    const math_module = b.createModule(.{
        .root_source_file = b.path("core/math/math.zig"),
        .target = target,
        .optimize = optimize,
    });

    const graph_module = b.createModule(.{
        .root_source_file = b.path("core/graph/graph.zig"),
        .target = target,
        .optimize = optimize,
    });

    const material_module = b.createModule(.{
        .root_source_file = b.path("core/material/graph.zig"),
        .target = target,
        .optimize = optimize,
    });

    // The host export layer carries the render stub: unit tests cannot
    // exercise Metal, and the harness plus device demos are the executable
    // truth for the real backend. Platform libraries built by the ios step
    // link the real binding.
    const render_stub_module = b.createModule(.{
        .root_source_file = b.path("adapters/bgfx/render_stub.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "math", .module = math_module }},
    });

    const abi_module = b.createModule(.{
        .root_source_file = b.path("core/abi/abi.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "graph", .module = graph_module },
            .{ .name = "math", .module = math_module },
            .{ .name = "render", .module = render_stub_module },
        },
    });

    const gosslens_lib = b.addLibrary(.{
        .name = "gosslens",
        .linkage = .static,
        .root_module = abi_module,
    });
    b.installArtifact(gosslens_lib);

    // The C SDK: the same abi_module packaged for a plain C consumer. The
    // shared library folds every transitive backend into one self-contained
    // object; the static archive rides alongside for zig cc callers. The
    // staged header is the one in include/, so building this is the ABI check.
    const gosslens_shared = b.addLibrary(.{
        .name = "gosslens",
        .linkage = .dynamic,
        .root_module = abi_module,
    });
    const c_step = b.step("c", "Stage the C SDK under zig-out/c: static + shared libgosslens and the C ABI header");
    c_step.dependOn(&b.addInstallArtifact(gosslens_lib, .{
        .dest_dir = .{ .override = .{ .custom = "c/lib" } },
    }).step);
    c_step.dependOn(&b.addInstallArtifact(gosslens_shared, .{
        .dest_dir = .{ .override = .{ .custom = "c/lib" } },
    }).step);
    c_step.dependOn(&b.addInstallFileWithDir(
        b.path("include/gosslens.h"),
        .{ .custom = "c/include" },
        "gosslens.h",
    ).step);

    // Below the staging it depends on, because the step needs that handle.
    {
        const cmd = cDemoCommand(b, c_step);
        sdk_check_step.dependOn(&cmd.step);
        ci_step.dependOn(&cmd.step);
    }

    const abi_dump_module = b.createModule(.{
        .root_source_file = b.path("tools/abi_dump.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "abi", .module = abi_module }},
    });
    const gosslens_header_text = readFromRoot(b, "include/gosslens.h", .limited(1 << 20)) catch @panic("include/gosslens.h unreadable");
    const abi_dump_options = b.addOptions();
    abi_dump_options.addOption([]const u8, "gosslens_header", gosslens_header_text);
    abi_dump_module.addOptions("build_options", abi_dump_options);
    const abi_dump_exe = b.addExecutable(.{
        .name = "abi_dump",
        .root_module = abi_dump_module,
    });
    b.installArtifact(abi_dump_exe);

    const abi_check = b.addRunArtifact(abi_dump_exe);
    abi_check.setCwd(b.path("."));
    addUserArgsOr(abi_check, &.{ "--check", "tools/abi-baseline.txt" });
    const abi_step = b.step("abi", "Check the ABI surface and header minor against the baseline (zig build abi-update regenerates both)");
    abi_step.dependOn(&abi_check.step);
    ci_step.dependOn(abi_step);

    const abi_update = b.addRunArtifact(abi_dump_exe);
    abi_update.setCwd(b.path("."));
    abi_update.addArgs(&.{ "--update", "tools/abi-baseline.txt", "include/gosslens.h" });
    const abi_update_step = b.step("abi-update", "Regenerate the ABI baseline and stamp GOSS_ABI_MINOR from the derived surface");
    abi_update_step.dependOn(&abi_update.step);

    // A bare header is not a translation unit, so the compile check goes
    // through a generated file that includes it. C99 proves the header stays
    // C99-clean; C11 activates the static asserts on the frozen layouts.
    const header_tu = b.addWriteFiles().add("gosslens_header_check.c", "#include <gosslens.h>\n");
    for ([_][]const u8{ "c99", "c11" }) |std_name| {
        const header_module = b.createModule(.{ .target = target, .optimize = optimize });
        header_module.addCSourceFile(.{
            .file = header_tu,
            .flags = &.{ b.fmt("-std={s}", .{std_name}), "-Werror" },
        });
        header_module.addIncludePath(b.path("include"));
        const header_object = b.addObject(.{
            .name = b.fmt("gosslens_header_{s}", .{std_name}),
            .root_module = header_module,
        });
        abi_step.dependOn(&header_object.step);
    }

    const vendor_sync_module = b.createModule(.{
        .root_source_file = b.path("tools/vendor_sync.zig"),
        .target = target,
        .optimize = optimize,
    });
    const vendor_sync_exe = b.addExecutable(.{
        .name = "vendor_sync",
        .root_module = vendor_sync_module,
    });
    const run_vendor_sync = b.addRunArtifact(vendor_sync_exe);
    run_vendor_sync.setCwd(b.path("."));
    addUserArgs(run_vendor_sync);
    const vendor_step = b.step("vendor-sync", "Fetch and verify vendored trees from third_party pins (-- --check to verify only)");
    vendor_step.dependOn(&run_vendor_sync.step);
    {
        const vendor_check = b.addRunArtifact(vendor_sync_exe);
        vendor_check.setCwd(b.path("."));
        vendor_check.addArgs(&.{"--check"});
        ci_step.dependOn(&vendor_check.step);
        const release_tests = b.addSystemCommand(&.{ b.graph.zig_exe, "build", "test", "-Doptimize=ReleaseFast" });
        release_tests.setCwd(b.path("."));
        ci_step.dependOn(&release_tests.step);
    }

    const fetch_models_module = b.createModule(.{
        .root_source_file = b.path("tools/fetch_models.zig"),
        .target = target,
        .optimize = optimize,
    });
    const fetch_models_exe = b.addExecutable(.{
        .name = "fetch_models",
        .root_module = fetch_models_module,
    });
    const run_fetch_models = b.addRunArtifact(fetch_models_exe);
    run_fetch_models.setCwd(b.path("."));
    addUserArgs(run_fetch_models);
    const fetch_models_step = b.step("fetch-models", "Fetch and verify model files from third_party/models.lock (-- --check to verify only)");
    fetch_models_step.dependOn(&run_fetch_models.step);
    {
        const models_check = b.addRunArtifact(fetch_models_exe);
        models_check.setCwd(b.path("."));
        models_check.addArgs(&.{"--check"});
        ci_step.dependOn(&models_check.step);
    }

    const tracking_cores = trackingCoreModules(b, target, optimize, math_module);
    const bundle_module = tracking_cores.bundle;
    const detector_module = tracking_cores.detector;
    const sampler_module = tracking_cores.sampler;
    const face_module = tracking_cores.face;
    const hand_core_module = tracking_cores.hand;
    const pose_core_module = tracking_cores.pose;
    const pet_core_module = tracking_cores.pet;
    const pet_face_core_module = tracking_cores.pet_face;
    const object_core_module = tracking_cores.object;
    const face_mesh_topology_module = tracking_cores.face_mesh_topology;
    const face_geometry_core_module = tracking_cores.face_geometry;
    const tracker_module = tracking_cores.tracker;
    const face106_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/face106.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "face", .module = face_module }},
    });
    const segment_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/segment.zig"),
        .target = target,
        .optimize = optimize,
    });
    abi_module.addImport("face", face_module);
    abi_module.addImport("hand", hand_core_module);
    abi_module.addImport("pose", pose_core_module);
    abi_module.addImport("pet", pet_core_module);
    abi_module.addImport("pet_face", pet_face_core_module);
    abi_module.addImport("object", object_core_module);
    abi_module.addImport("face_geometry", face_geometry_core_module);
    abi_module.addImport("png", pngModule(b, target, optimize));
    abi_module.addImport("gif", gifModule(b, target, optimize));
    abi_module.addImport("jpeg", jpegModule(b, target, optimize));
    abi_module.addImport("color", colorModule(b, target, optimize));
    abi_module.addImport("media_recording", recordingModule(b, target, optimize, math_module, null));
    abi_module.addImport("media", mediaCoreModule(b, target, optimize, math_module));
    abi_module.addImport("perception", perceptionModule(b, target, optimize));
    abi_module.addImport("safety", safetyModule(b, target, optimize));
    abi_module.addImport("spatial", spatialModule(b, target, optimize, math_module));
    abi_module.addImport("fx_host", fxHostModule(b, target, optimize));
    abi_module.addImport("navmesh", navmeshModule(b, target, optimize));
    abi_module.addImport("text", textModule(b, target, optimize));
    abi_module.addImport("memory", memoryModule(b, target, optimize));
    abi_module.addImport("screen", screenModule(b, target, optimize));
    abi_module.addImport("screen_capture", screenCaptureModule(b, target, optimize));
    abi_module.addImport("media_video", mediaVideoModule(b, target, optimize, null));
    abi_module.addImport("photo", photoModule(b, target, optimize, null));
    const fft_abi_module = fftModule(b, target, optimize);
    abi_module.addImport("audio_analysis", audioAnalysisModule(b, target, optimize, fft_abi_module));
    abi_module.addImport("audio_mix", audioMixModule(b, target, optimize));
    abi_module.addImport("sfx", sfxModule(b, target, optimize));
    abi_module.addImport("music", musicModule(b, target, optimize));
    abi_module.addImport("barcode", barcodeModule(b, target, optimize));
    abi_module.addImport("medialib", medialibModule(b, target, optimize));
    abi_module.addImport("archive", bundle_module);
    abi_module.addImport("edit", editModule(b, target, optimize, fft_abi_module));
    abi_module.addImport("qr", qrModule(b, target, optimize));
    abi_module.addImport("flash", flashModule(b, target, optimize));
    abi_module.addImport("formant", formantModule(b, target, optimize, fft_abi_module));
    abi_module.addImport("voice_convert", voiceConvertModule(b, target, optimize));
    abi_module.addImport("identity_face", identityFaceModule(b, target, optimize));
    abi_module.addImport("wardrobe_transfer", wardrobeTransferModule(b, target, optimize));
    abi_module.addImport("instance_matte", instanceMatteModule(b, target, optimize));
    abi_module.addImport("pitch", pitchModule(b, target, optimize));
    abi_module.addImport("separate", separateModule(b, target, optimize, fft_abi_module));
    abi_module.addImport("fingerprint", fingerprintModule(b, target, optimize, fft_abi_module));
    abi_module.addImport("layout", compositeLayoutModule(b, target, optimize));
    abi_module.addImport("geo", geoModule(b, target, optimize));
    abi_module.addImport("world_mesh", worldMeshModule(b, target, optimize));
    abi_module.addImport("font", fontModule(b, target, optimize));
    abi_module.addImport("stroke", strokeModule(b, target, optimize));
    abi_module.addImport("world_board", worldBoardModule(b, target, optimize));
    const have_jolt = vendorHas(b, &.{".vendor/jolt/Jolt/Jolt.h"});
    const have_quickjs = vendorHas(b, &.{".vendor/quickjs-ng/quickjs.h"});
    const have_miniaudio = vendorHas(b, &.{".vendor/miniaudio/miniaudio.h"});
    abi_module.addImport("physics", physicsModule(b, target, optimize, have_jolt));
    abi_module.addImport("script", scriptModule(b, target, optimize, have_quickjs));
    abi_module.addImport("audio_playback", audioPlaybackModule(b, target, optimize, have_miniaudio));
    abi_module.addImport("particles", particlesModule(b, target, optimize));
    abi_module.addImport("sph", sphModule(b, target, optimize));
    abi_module.addImport("tracking", trackingStubModule(b, target, optimize, face_module, hand_core_module, pose_core_module, pet_core_module, pet_face_core_module, object_core_module, math_module));
    abi_module.addImport("segmentation", segmentationStubModule(b, target, optimize, math_module));
    const stub_ml_tensor_host = mlTensorModule(b, target, optimize);
    {
        // The onnx rail, not a refusal: this library carries no vendored C++ and
        // the onnx engine needs none, so a model still runs and the text rail with it.
        const host_ml_infer = mlInferOnnxModule(b, target, optimize, math_module, stub_ml_tensor_host, tracking_cores.sampler);
        abi_module.addImport("ml_infer", host_ml_infer);
        abi_module.addImport("text_infer", textInferModule(b, target, optimize, host_ml_infer));
    }
    abi_module.addImport("diffusion", diffusionOnnxModule(b, target, optimize, math_module, stub_ml_tensor_host, tracking_cores.sampler));
    abi_module.addImport("beauty", beautyStubModule(b, target, optimize, face_module));
    abi_module.addImport("face106", face106_module);

    const lens_manifest_module = b.createModule(.{
        .root_source_file = b.path("core/lens/manifest.zig"),
        .target = target,
        .optimize = optimize,
    });
    lens_manifest_module.addImport("material", material_module);
    const lens_trigger_module = b.createModule(.{
        .root_source_file = b.path("core/lens/trigger.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "face", .module = face_module }, .{ .name = "hand", .module = hand_core_module }, .{ .name = "pose", .module = pose_core_module }, .{ .name = "pet", .module = pet_core_module }, .{ .name = "object", .module = object_core_module } },
    });
    const lens_animation_module = b.createModule(.{
        .root_source_file = b.path("core/lens/animation.zig"),
        .target = target,
        .optimize = optimize,
    });

    const lens_runtime_module = b.createModule(.{
        .root_source_file = b.path("core/lens/runtime.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "graph", .module = graph_module },
            .{ .name = "manifest", .module = lens_manifest_module },
            .{ .name = "trigger", .module = lens_trigger_module },
            .{ .name = "animation", .module = lens_animation_module },
            .{ .name = "face", .module = face_module },
        },
    });
    lens_runtime_module.addImport("logic", logicModule(b, target, optimize, lens_trigger_module));
    abi_module.addImport("manifest", lens_manifest_module);
    abi_module.addImport("trigger", lens_trigger_module);
    abi_module.addImport("runtime", lens_runtime_module);
    abi_module.addImport("gesture", gestureModule(b, target, optimize));

    const lens_validator_module = b.createModule(.{
        .root_source_file = b.path("lenses/validator/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "manifest", .module = lens_manifest_module },
            .{ .name = "trigger", .module = lens_trigger_module },
            .{ .name = "material", .module = material_module },
            .{ .name = "compat", .module = zig_compat_module },
            .{ .name = "edit", .module = editModule(b, target, optimize, fftModule(b, target, optimize)) },
        },
    });
    const lens_validator_exe = b.addExecutable(.{
        .name = "lens_validator",
        .root_module = lens_validator_module,
    });
    b.installArtifact(lens_validator_exe);

    // The gosslens command: the headless authoring workflow over the same
    // validator and parser the engine uses. Its self test drives every
    // subcommand on a scratch bundle, so a subcommand nobody can run fails here.
    const cli_module = b.createModule(.{
        .root_source_file = b.path("tools/gosslens_cli.zig"),
        .target = target,
        .optimize = optimize,
    });
    cli_module.addImport("validator", lens_validator_module);
    cli_module.addImport("manifest", lens_manifest_module);
    cli_module.addImport("compat", zig_compat_module);
    const cli_exe = b.addExecutable(.{
        .name = "gosslens",
        .root_module = cli_module,
    });
    b.installArtifact(cli_exe);
    const cli_selftest = b.addRunArtifact(cli_exe);
    cli_selftest.setCwd(b.path("."));
    cli_selftest.addArgs(&.{ "selftest", "zig-out/cli-selftest" });
    // The benchmark package itself, packed and signed: the artwork, the lens
    // and the template travel as one archive a host can check before it runs.
    const paper_pack = b.addRunArtifact(cli_exe);
    paper_pack.setCwd(b.path("."));
    paper_pack.addArgs(&.{ "pack", "lenses/reference/paper-memories", "zig-out/packages" });
    const paper_keygen = b.addRunArtifact(cli_exe);
    paper_keygen.setCwd(b.path("."));
    paper_keygen.addArgs(&.{ "keygen", "zig-out/packages/paper-memories.key" });
    paper_keygen.step.dependOn(&paper_pack.step);
    const paper_sign = b.addRunArtifact(cli_exe);
    paper_sign.setCwd(b.path("."));
    paper_sign.addArgs(&.{ "sign", "zig-out/packages/paper-memories.glens", "zig-out/packages/paper-memories.key" });
    paper_sign.step.dependOn(&paper_keygen.step);
    const paper_verify = b.addRunArtifact(cli_exe);
    paper_verify.setCwd(b.path("."));
    paper_verify.addArgs(&.{ "verify", "zig-out/packages/paper-memories.glens", "zig-out/packages/paper-memories.key.pub" });
    paper_verify.step.dependOn(&paper_sign.step);
    b.step("paper-package", "Pack, sign and verify the benchmark package").dependOn(&paper_verify.step);

    // The same package read by an independent consumer: the standard library's
    // own zip reader and JSON parser, nothing of this project's.
    const interop = b.addSystemCommand(&.{ "python3", "tools/package_interop.py", "zig-out/packages/paper-memories.glens" });
    interop.setCwd(b.path("."));
    interop.step.dependOn(&paper_verify.step);
    b.step("package-interop", "Read a package with an independent consumer's own tools").dependOn(&interop.step);

    // What a third party runs on a bundle of their own before they ship it,
    // ending in a read by tools none of this project wrote.
    const accept_bundle = b.option([]const u8, "accept-bundle", "The bundle directory a developer submits for acceptance") orelse "lenses/reference/paper-memories";
    const accept_name = std.fs.path.basename(accept_bundle);
    const accept_validate = b.addRunArtifact(lens_validator_exe);
    accept_validate.setCwd(b.path("."));
    accept_validate.addArg(accept_bundle);
    const accept_pack = b.addRunArtifact(cli_exe);
    accept_pack.setCwd(b.path("."));
    accept_pack.addArgs(&.{ "pack", accept_bundle, "zig-out/accept" });
    accept_pack.step.dependOn(&accept_validate.step);
    const accept_glens = b.fmt("zig-out/accept/{s}.glens", .{accept_name});
    const accept_key = b.fmt("zig-out/accept/{s}.key", .{accept_name});
    const accept_keygen = b.addRunArtifact(cli_exe);
    accept_keygen.setCwd(b.path("."));
    accept_keygen.addArgs(&.{ "keygen", accept_key });
    accept_keygen.step.dependOn(&accept_pack.step);
    const accept_sign = b.addRunArtifact(cli_exe);
    accept_sign.setCwd(b.path("."));
    accept_sign.addArgs(&.{ "sign", accept_glens, accept_key });
    accept_sign.step.dependOn(&accept_keygen.step);
    const accept_verify = b.addRunArtifact(cli_exe);
    accept_verify.setCwd(b.path("."));
    accept_verify.addArgs(&.{ "verify", accept_glens, b.fmt("{s}.pub", .{accept_key}) });
    accept_verify.step.dependOn(&accept_sign.step);
    const accept_read = b.addSystemCommand(&.{ "python3", "tools/package_interop.py", accept_glens });
    accept_read.setCwd(b.path("."));
    accept_read.step.dependOn(&accept_verify.step);
    b.step("developer-accept", "Validate, pack, sign, verify and independently read a developer's bundle (-Daccept-bundle=<dir>)").dependOn(&accept_read.step);

    const cli_proof_step = b.step("cli-proof", "Drive the gosslens cli end to end on a scratch bundle");
    cli_proof_step.dependOn(&cli_selftest.step);
    ci_step.dependOn(&cli_selftest.step);
    const lens_validate_step = b.step("lens-validate", "Validate a .glens bundle (-- <bundle-path>)");
    const lens_validate_run = b.addRunArtifact(lens_validator_exe);
    lens_validate_run.setCwd(b.path("."));
    addUserArgs(lens_validate_run);
    lens_validate_step.dependOn(&lens_validate_run.step);

    // The validator runs against every reference lens, in CI. One
    // bundle failing validation fails the build.
    // Deliberately NOT wired into ci_step: lens_validator_exe always
    // depends on a real shaderc (the CLI's whole point is giving a real
    // answer), and ci_step is the fast default path the "gates" job's
    // 15 minute budget assumes stays free of that cold C++ toolchain
    // build - the exact mistake that already broke this job once. The
    // "lens-shaders" hosted job, which already opts into shaderc's
    // build cost, runs this step explicitly instead.
    const lens_reference_step = b.step("lens-validate-reference", "Validate every bundle under lenses/reference/");
    for (listReferenceLenses(b)) |lens_dir| {
        const run = b.addRunArtifact(lens_validator_exe);
        run.setCwd(b.path("."));
        run.addArg(lens_dir);
        lens_reference_step.dependOn(&run.step);
    }

    // Packages every reference lens into .lens-packages/<name> (compiled
    // shader bytecode alongside the source) - the
    // tracking harness activates from there to prove shader.pass nodes
    // against a real packaged bundle, not a hand-built one.
    // The editing path proved in a real browser: the page imports stills,
    // plans a reel, opens it as a project and paces an export over the wasm
    // core, and the proof reads the result off the page.
    {
        const bundle = b.addSystemCommand(&.{ "/bin/sh", "-c", "cd sdk/ts/demo && bun build ./edit-page.ts --outfile=./edit.js --format=esm" });
        const prove = b.addSystemCommand(&.{ "/bin/sh", "-c", "cd sdk/ts/demo && bun run edit-prove.ts" });
        prove.step.dependOn(&bundle.step);
        b.step("web-edit-prove", "Prove the editing path in a real browser over the wasm core").dependOn(&prove.step);
    }

    const lens_package_reference_step = b.step("lens-package-reference", "Package every bundle under lenses/reference/ into .lens-packages/");
    for (listReferenceLenses(b)) |lens_dir| {
        const run = b.addRunArtifact(lens_validator_exe);
        run.setCwd(b.path("."));
        run.addArg(lens_dir);
        run.addArg("--package");
        run.addArg(b.fmt(".lens-packages/{s}", .{std.fs.path.basename(lens_dir)}));
        lens_package_reference_step.dependOn(&run.step);
    }

    // Every character package built the same way a reference lens is, from the
    // same validator, so a character is a package a client can activate.
    const ensemble_package_step = b.step("ensemble-package", "Package every whole look into .lens-packages/");
    for (listLensesUnder(b, "lenses/ensembles")) |lens_dir| {
        const run = b.addRunArtifact(lens_validator_exe);
        run.setCwd(b.path("."));
        run.addArg(lens_dir);
        run.addArg("--package");
        run.addArg(b.fmt(".lens-packages/{s}", .{std.fs.path.basename(lens_dir)}));
        ensemble_package_step.dependOn(&run.step);
    }

    const environment_package_step = b.step("environment-package", "Package every backdrop into .lens-packages/");
    for (listLensesUnder(b, "lenses/environments")) |lens_dir| {
        const run = b.addRunArtifact(lens_validator_exe);
        run.setCwd(b.path("."));
        run.addArg(lens_dir);
        run.addArg("--package");
        run.addArg(b.fmt(".lens-packages/{s}", .{std.fs.path.basename(lens_dir)}));
        environment_package_step.dependOn(&run.step);
    }

    const wardrobe_package_step = b.step("wardrobe-package", "Package every worn piece into .lens-packages/");
    for (listLensesUnder(b, "lenses/wardrobe")) |lens_dir| {
        const run = b.addRunArtifact(lens_validator_exe);
        run.setCwd(b.path("."));
        run.addArg(lens_dir);
        run.addArg("--package");
        run.addArg(b.fmt(".lens-packages/{s}", .{std.fs.path.basename(lens_dir)}));
        wardrobe_package_step.dependOn(&run.step);
    }

    const character_package_step = b.step("character-package", "Package every character into .lens-packages/");
    for (listLensesUnder(b, "lenses/characters")) |lens_dir| {
        const run = b.addRunArtifact(lens_validator_exe);
        run.setCwd(b.path("."));
        run.addArg(lens_dir);
        run.addArg("--package");
        run.addArg(b.fmt(".lens-packages/{s}", .{std.fs.path.basename(lens_dir)}));
        character_package_step.dependOn(&run.step);
    }

    const beauty_package_step = b.step("beauty-package", "Package every beauty piece into .lens-packages/");
    for (listLensesUnder(b, "lenses/beauty")) |lens_dir| {
        const run = b.addRunArtifact(lens_validator_exe);
        run.setCwd(b.path("."));
        run.addArg(lens_dir);
        run.addArg("--package");
        run.addArg(b.fmt(".lens-packages/{s}", .{std.fs.path.basename(lens_dir)}));
        beauty_package_step.dependOn(&run.step);
    }

    const voice_package_step = b.step("voice-package", "Package every voice into .lens-packages/");
    for (listLensesUnder(b, "lenses/voices")) |lens_dir| {
        const run = b.addRunArtifact(lens_validator_exe);
        run.setCwd(b.path("."));
        run.addArg(lens_dir);
        run.addArg("--package");
        run.addArg(b.fmt(".lens-packages/{s}", .{std.fs.path.basename(lens_dir)}));
        voice_package_step.dependOn(&run.step);
    }

    // The five catalogues as a client downloads them: one zip per lens and one
    // catalogue file per family in the shape the api serves, each url under the
    // family's own release.
    const catalogue_zip_step = b.step("catalogue-zip", "Zip every catalogue lens and write the catalogue file per family");
    const catalogue_root = b.option([]const u8, "catalogue-url", "Where catalogue releases are downloaded from") orelse "https://github.com/myzonerocks/gosslens/releases/download";
    const catalogue_edition = b.option([]const u8, "catalogue-edition", "The catalogue releases' edition number") orelse "1";
    const catalogue_families = [_]struct { dir: []const u8, packaged: *std.Build.Step }{
        .{ .dir = "lenses/wardrobe", .packaged = wardrobe_package_step },
        .{ .dir = "lenses/characters", .packaged = character_package_step },
        .{ .dir = "lenses/ensembles", .packaged = ensemble_package_step },
        .{ .dir = "lenses/environments", .packaged = environment_package_step },
        .{ .dir = "lenses/voices", .packaged = voice_package_step },
        .{ .dir = "lenses/beauty", .packaged = beauty_package_step },
    };
    // One step per family as well, so a lane can publish the families as
    // separate short jobs rather than one long one a runner may not outlive.
    for (catalogue_families) |family| {
        const name = std.fs.path.basename(family.dir);
        const run = b.addSystemCommand(&.{ "/bin/sh", "tools/catalogue-publish.sh" });
        run.setCwd(b.path("."));
        run.addArg(family.dir);
        run.addArg(b.fmt("{s}/catalogue-{s}-{s}", .{ catalogue_root, name, catalogue_edition }));
        run.setName(b.fmt("catalogue-zip {s}", .{name}));
        run.step.dependOn(family.packaged);
        catalogue_zip_step.dependOn(&run.step);
        b.step(b.fmt("catalogue-zip-{s}", .{name}), b.fmt("Zip the {s} catalogue and write its catalogue file", .{name})).dependOn(&run.step);
    }

    // Every packaged lens zipped and each archive checked the way a client checks
    // it. No probe for the archiver: a step that skips itself when a tool is
    // missing is a gate that quietly does nothing.
    const lens_zip_step = b.step("lens-zip", "Zip every packaged reference lens and verify each archive against its sidecar");
    for (listReferenceLenses(b)) |lens_dir| {
        const name = std.fs.path.basename(lens_dir);
        const run = b.addSystemCommand(&.{ "/bin/sh", "tools/lens-zip.sh" });
        run.setCwd(b.path("."));
        run.addArg(b.fmt(".lens-packages/{s}", .{name}));
        run.addArg("zig-out/lens-zips");
        run.setName(b.fmt("lens-zip {s}", .{name}));
        run.step.dependOn(lens_package_reference_step);
        lens_zip_step.dependOn(&run.step);
    }
    ci_step.dependOn(lens_zip_step);

    const media_core_tests = b.addTest(.{ .root_module = mediaCoreModule(b, target, optimize, math_module) });
    // The record format's own tests. Every other module that holds them is a test root
    // here; this one was reached only as an import, where a module's tests never run, and
    // the section mask answering for a section it had been given went unnoticed for it.
    const perception_tests = b.addTest(.{ .root_module = perceptionModule(b, target, optimize) });
    const safety_tests = b.addTest(.{ .root_module = safetyModule(b, target, optimize) });
    // The text rail's own sampler and crop tests, an import everywhere else and so a root nowhere.
    const text_infer_tests = b.addTest(.{ .root_module = textInferModule(b, target, optimize, mlInferOnnxModule(b, target, optimize, math_module, stub_ml_tensor_host, tracking_cores.sampler)) });
    const text_core_tests = b.addTest(.{ .root_module = textModule(b, target, optimize) });
    const screen_core_tests = b.addTest(.{ .root_module = screenModule(b, target, optimize) });
    const screen_capture_tests = b.addTest(.{ .root_module = screenCaptureModule(b, target, optimize) });
    const memory_core_tests = b.addTest(.{ .root_module = memoryModule(b, target, optimize) });
    const spatial_core_tests = b.addTest(.{ .root_module = spatialModule(b, target, optimize, math_module) });
    // The spatial session's own tests: a headset or a browser session drives
    // the engine through this, and nothing else is a root for it.
    const xr_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("core/spatial/xr.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    // The determinism gate: the same input stream must produce the same records.
    const determinism_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("harness/determinism.zig"),
        .target = target,
        .optimize = optimize,
    }) });

    // The media harness: the checks that belong to the contracts rather than to a
    // rendered frame, so they need no window and no gpu. What needs a real
    // composite stays in conformance beside the other rendered proofs.
    const media_harness = b.addExecutable(.{
        .name = "gosslens-media-harness",
        .root_module = b.createModule(.{
            .root_source_file = b.path("harness/media.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "media", .module = mediaCoreModule(b, target, optimize, math_module) }},
        }),
    });
    const media_harness_step = b.step("media-harness", "Run the media contract harness");
    const run_media_harness = b.addRunArtifact(media_harness);
    media_harness_step.dependOn(&run_media_harness.step);
    ci_step.dependOn(&run_media_harness.step);
    // The published specifications check themselves: every vector beside an
    // edition's text runs against the implementation that claims to read it.
    const spec_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("spec/conformance.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "edit", .module = editModule(b, target, optimize, fftModule(b, target, optimize)) },
            .{ .name = "lens_manifest", .module = lens_manifest_module },
            .{ .name = "lens_runtime", .module = lens_runtime_module },
            .{ .name = "perception", .module = perceptionModule(b, target, optimize) },
        },
    }) });

    const quiet_tests = b.addTest(.{ .root_module = quietModule(b, target, optimize) });
    const gate_tests = b.addTest(.{ .root_module = gate_module });
    const api_check_tests = b.addTest(.{ .root_module = api_check_module });
    const bundle_tests = b.addTest(.{ .root_module = bundle_module });
    const detector_tests = b.addTest(.{ .root_module = detector_module });
    const sampler_tests = b.addTest(.{ .root_module = sampler_module });
    const face_tests = b.addTest(.{ .root_module = face_module });
    const pose_tests = b.addTest(.{ .root_module = pose_core_module });
    const pet_tests = b.addTest(.{ .root_module = pet_core_module });
    const pet_face_tests = b.addTest(.{ .root_module = pet_face_core_module });
    const object_tests = b.addTest(.{ .root_module = object_core_module });
    const edit_tests = b.addTest(.{ .root_module = editModule(b, target, optimize, fftModule(b, target, optimize)) });
    const wav_tests = b.addTest(.{ .root_module = wavModule(b, target, optimize) });
    const face_mesh_topology_tests = b.addTest(.{ .root_module = face_mesh_topology_module });
    const lash_mesh_tests = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("core/tracking/lash_mesh.zig"), .target = target, .optimize = optimize }) });
    const gesture_tests = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("core/input/gesture.zig"), .target = target, .optimize = optimize }) });
    const ml_tensor_tests = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("core/tracking/ml_tensor.zig"), .target = target, .optimize = optimize }) });
    const onnx_tests = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("adapters/tracking/onnx.zig"), .target = target, .optimize = optimize }) });
    const diffusion_schedule_tests = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("core/tracking/diffusion_schedule.zig"), .target = target, .optimize = optimize }) });
    const optical_flow_tests = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("core/tracking/optical_flow.zig"), .target = target, .optimize = optimize }) });
    const ml_delegate_tests = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("core/tracking/ml_delegate.zig"), .target = target, .optimize = optimize }) });
    const logic_tests = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path("core/lens/logic.zig"), .target = target, .optimize = optimize, .imports = &.{.{ .name = "trigger", .module = lens_trigger_module }} }) });
    const face_geometry_tests = b.addTest(.{ .root_module = face_geometry_core_module });
    const tracker_tests = b.addTest(.{ .root_module = tracker_module });
    const face106_tests = b.addTest(.{ .root_module = face106_module });
    const segment_tests = b.addTest(.{ .root_module = segment_module });
    const blob_tests = b.addTest(.{ .root_module = blobModule(b, target, optimize) });
    const math_tests = b.addTest(.{ .root_module = math_module });
    const material_tests = b.addTest(.{ .root_module = material_module });
    const fit_tests = b.addTest(.{ .root_module = fitModule(b, target, optimize) });
    const png_tests = b.addTest(.{ .root_module = pngModule(b, target, optimize) });
    const gif_tests = b.addTest(.{ .root_module = gifModule(b, target, optimize) });
    const jpeg_tests = b.addTest(.{ .root_module = jpegModule(b, target, optimize) });
    const color_tests = b.addTest(.{ .root_module = colorModule(b, target, optimize) });
    const audio_analysis_tests = b.addTest(.{ .root_module = audioAnalysisModule(b, target, optimize, fftModule(b, target, optimize)) });
    const pitch_tests = b.addTest(.{ .root_module = pitchModule(b, target, optimize) });
    const separate_tests = b.addTest(.{ .root_module = separateModule(b, target, optimize, fftModule(b, target, optimize)) });
    const audio_mix_tests = b.addTest(.{ .root_module = audioMixModule(b, target, optimize) });
    const sfx_tests = b.addTest(.{ .root_module = sfxModule(b, target, optimize) });
    const music_tests = b.addTest(.{ .root_module = musicModule(b, target, optimize) });
    const barcode_tests = b.addTest(.{ .root_module = barcodeModule(b, target, optimize) });
    // The PCM conversion the Android AAC encoder input consumes, proven
    // on the host since the NDK codec itself only exists on device.
    const pcm_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("adapters/media/pcm.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    const medialib_tests = b.addTest(.{ .root_module = medialibModule(b, target, optimize) });
    const qr_tests = b.addTest(.{ .root_module = qrModule(b, target, optimize) });
    const flash_tests = b.addTest(.{ .root_module = flashModule(b, target, optimize) });
    const fft_tests = b.addTest(.{ .root_module = fftModule(b, target, optimize) });
    const formant_tests = b.addTest(.{ .root_module = formantModule(b, target, optimize, fftModule(b, target, optimize)) });
    const fingerprint_tests = b.addTest(.{ .root_module = fingerprintModule(b, target, optimize, fftModule(b, target, optimize)) });
    const composite_layout_tests = b.addTest(.{ .root_module = compositeLayoutModule(b, target, optimize) });
    const geo_tests = b.addTest(.{ .root_module = geoModule(b, target, optimize) });
    const world_mesh_tests = b.addTest(.{ .root_module = worldMeshModule(b, target, optimize) });
    const font_tests = b.addTest(.{ .root_module = fontModule(b, target, optimize) });
    const stroke_tests = b.addTest(.{ .root_module = strokeModule(b, target, optimize) });
    const world_board_tests = b.addTest(.{ .root_module = worldBoardModule(b, target, optimize) });
    const graph_tests = b.addTest(.{ .root_module = graph_module });
    const abi_tests = b.addTest(.{ .root_module = abi_module });
    const abi_dump_tests = b.addTest(.{ .root_module = abi_dump_module });
    const vendor_sync_tests = b.addTest(.{ .root_module = vendor_sync_module });
    const fetch_models_tests = b.addTest(.{ .root_module = fetch_models_module });
    const lens_manifest_tests = b.addTest(.{ .root_module = lens_manifest_module });
    const lens_trigger_tests = b.addTest(.{ .root_module = lens_trigger_module });
    const lens_animation_tests = b.addTest(.{ .root_module = lens_animation_module });
    const lens_runtime_tests = b.addTest(.{ .root_module = lens_runtime_module });
    const test_step = b.step("test", "Run all tests");
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = voiceConvertModule(b, target, optimize) })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = identityFaceModule(b, target, optimize) })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = wardrobeTransferModule(b, target, optimize) })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = instanceMatteModule(b, target, optimize) })).step);
    // The image-effect host, driven by real plugins compiled beside it. Its own
    // module instance rather than the engine's: those plugins belong to the
    // proof, not to the engine.
    const fx_host_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("core/fx/fx_host.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "ofx_c", .module = fxHeaders(b, target, optimize).createModule() }},
    }) });
    fx_host_tests.root_module.addIncludePath(b.path(".vendor/openfx/include"));
    fx_host_tests.root_module.addCSourceFile(.{ .file = b.path("core/fx/fx_varargs.c"), .flags = &.{ "-std=c99", "-fno-sanitize=undefined" } });
    fx_host_tests.root_module.addCSourceFile(.{ .file = b.path("examples/openfx-reference/dissolve.c"), .flags = &.{"-std=c11"} });
    // The upstream project's own example plugin, unmodified, compiled from the
    // pinned tree: an effect somebody else wrote, run by this host.
    fx_host_tests.root_module.addCSourceFile(.{ .file = b.path(".vendor/openfx/Examples/Invert/invert.cpp"), .flags = &.{ "-std=c++17", "-DOFX_EXTENSIONS_NUKE=0" } });
    fx_host_tests.root_module.link_libc = true;
    fx_host_tests.root_module.link_libcpp = true;
    test_step.dependOn(&b.addRunArtifact(fx_host_tests).step);
    test_step.dependOn(&b.addRunArtifact(xr_tests).step);
    // The grading interchange's own tests: a correction and a look file read
    // and written, which nothing else roots.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("core/media/grade.zig"),
        .target = target,
        .optimize = optimize,
    }) })).step);
    // One timeline across everything perceived, which nothing else roots.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("core/perception/fusion.zig"),
        .target = target,
        .optimize = optimize,
    }) })).step);
    ci_step.dependOn(test_step);
    test_step.dependOn(&b.addRunArtifact(spec_tests).step);
    // The catalogue's own checks run with the rest: an avatar whose proportions
    // drift out of a person's range is one table edit away.
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("tools/wardrobe_catalogue.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "mesh", .module = meshBuildModule(b, target, optimize) },
            .{ .name = "face_geometry", .module = b.createModule(.{
                .root_source_file = b.path("core/tracking/face_geometry.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "math", .module = b.createModule(.{ .root_source_file = b.path("core/math/math.zig"), .target = target, .optimize = optimize }) }},
            }) },
        },
    }) })).step);
    test_step.dependOn(&b.addRunArtifact(media_core_tests).step);
    test_step.dependOn(&b.addRunArtifact(perception_tests).step);
    test_step.dependOn(&b.addRunArtifact(safety_tests).step);
    test_step.dependOn(&b.addRunArtifact(text_infer_tests).step);
    test_step.dependOn(&b.addRunArtifact(text_core_tests).step);
    test_step.dependOn(&b.addRunArtifact(screen_core_tests).step);
    // The desktop backends carry real logic a host can check without that host's
    // display: a channel placed by the server's mask, a pod built to the byte, a
    // frame copied at the producer's own stride, a file URI turned into a path.
    // They run on every host, and the capture itself waits on a Linux machine.
    const desktop_capture_tests = [_][]const u8{
        "adapters/screen/screen_capture_x11.zig",
        "adapters/screen/screen_capture_windows.zig",
        "adapters/screen/wayland_dbus.zig",
        "adapters/screen/wayland_pipewire.zig",
    };
    // The host tests above compile these for the host. Nothing compiled them for the
    // target they ship to, so the Linux dispatcher was built by no step at all and a
    // break in it would have reached a Linux machine before anything here noticed.
    const desktop_cross = b.step("desktop-cross", "Compile the desktop screen backends for the targets they ship to");
    ci_step.dependOn(desktop_cross);
    const desktop_cross_targets = [_]struct { name: []const u8, query: std.Target.Query }{
        .{ .name = "linux", .query = .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu } },
        .{ .name = "windows", .query = .{ .cpu_arch = .x86_64, .os_tag = .windows, .abi = .gnu } },
    };
    // Through the same factory the engine uses, and every declaration referenced: zig
    // analyses only what is reached, so compiling a backend as a bare root proved almost
    // nothing and passed over a type error a Linux runner found immediately.
    for (desktop_cross_targets) |entry| {
        const cross_target = b.resolveTargetQuery(entry.query);
        const obj = b.addObject(.{
            .name = b.fmt("cross_screen_{s}", .{entry.name}),
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/cross_ref.zig"),
                .target = cross_target,
                .optimize = .debug,
                .imports = &.{.{ .name = "screen_capture", .module = screenCaptureModule(b, cross_target, .debug) }},
            }),
        });
        desktop_cross.dependOn(&obj.step);
    }

    for (desktop_capture_tests) |path| {
        const module = b.createModule(.{
            .root_source_file = b.path(path),
            .target = target,
            .optimize = optimize,
        });
        module.link_libc = true;
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = module })).step);
    }

    test_step.dependOn(&b.addRunArtifact(screen_capture_tests).step);
    test_step.dependOn(&b.addRunArtifact(memory_core_tests).step);
    test_step.dependOn(&b.addRunArtifact(spatial_core_tests).step);
    test_step.dependOn(&b.addRunArtifact(determinism_tests).step);

    // The MCP server: the engine as tools an agent calls over JSON-RPC on
    // stdio, one static binary on the frozen C ABI. It is built on the tracking
    // abi in the inference block below so a tracker it turns on is real; the
    // steps are declared here so they exist whether or not vendors are synced.
    const mcp_step = b.step("mcp", "Run the MCP server on stdio");
    const c_tracking_step = b.step("c-tracking", "Stage the server C SDK under zig-out/c-tracking: libgosslens on the real tracking tier, inference runtime folded in, plus the header");
    const mcp_proof_step = b.step("mcp-proof", "Drive the built MCP server over stdio and check every tool answers");
    ci_step.dependOn(mcp_proof_step);
    {
        const mcp_tests = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path("tools/mcp/server.zig"),
            .target = target,
            .optimize = optimize,
        }) });
        test_step.dependOn(&b.addRunArtifact(mcp_tests).step);
    }
    test_step.dependOn(&b.addRunArtifact(quiet_tests).step);
    test_step.dependOn(&b.addRunArtifact(gate_tests).step);
    test_step.dependOn(&b.addRunArtifact(bundle_tests).step);
    test_step.dependOn(&b.addRunArtifact(detector_tests).step);
    test_step.dependOn(&b.addRunArtifact(sampler_tests).step);
    test_step.dependOn(&b.addRunArtifact(face_tests).step);
    test_step.dependOn(&b.addRunArtifact(pose_tests).step);
    test_step.dependOn(&b.addRunArtifact(pet_tests).step);
    test_step.dependOn(&b.addRunArtifact(pet_face_tests).step);
    test_step.dependOn(&b.addRunArtifact(object_tests).step);
    test_step.dependOn(&b.addRunArtifact(edit_tests).step);
    test_step.dependOn(&b.addRunArtifact(wav_tests).step);
    test_step.dependOn(&b.addRunArtifact(face_mesh_topology_tests).step);
    test_step.dependOn(&b.addRunArtifact(lash_mesh_tests).step);
    test_step.dependOn(&b.addRunArtifact(gesture_tests).step);
    test_step.dependOn(&b.addRunArtifact(logic_tests).step);
    test_step.dependOn(&b.addRunArtifact(ml_tensor_tests).step);
    test_step.dependOn(&b.addRunArtifact(onnx_tests).step);
    test_step.dependOn(&b.addRunArtifact(diffusion_schedule_tests).step);
    test_step.dependOn(&b.addRunArtifact(optical_flow_tests).step);
    test_step.dependOn(&b.addRunArtifact(ml_delegate_tests).step);
    test_step.dependOn(&b.addRunArtifact(face_geometry_tests).step);
    test_step.dependOn(&b.addRunArtifact(tracker_tests).step);
    test_step.dependOn(&b.addRunArtifact(face106_tests).step);
    test_step.dependOn(&b.addRunArtifact(segment_tests).step);
    test_step.dependOn(&b.addRunArtifact(blob_tests).step);
    test_step.dependOn(&b.addRunArtifact(math_tests).step);
    test_step.dependOn(&b.addRunArtifact(material_tests).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = particlesModule(b, target, optimize) })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = navmeshModule(b, target, optimize) })).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = sphModule(b, target, optimize) })).step);
    test_step.dependOn(&b.addRunArtifact(fit_tests).step);
    test_step.dependOn(&b.addRunArtifact(png_tests).step);
    test_step.dependOn(&b.addRunArtifact(gif_tests).step);
    test_step.dependOn(&b.addRunArtifact(jpeg_tests).step);
    test_step.dependOn(&b.addRunArtifact(color_tests).step);
    test_step.dependOn(&b.addRunArtifact(audio_analysis_tests).step);
    test_step.dependOn(&b.addRunArtifact(audio_mix_tests).step);
    test_step.dependOn(&b.addRunArtifact(sfx_tests).step);
    test_step.dependOn(&b.addRunArtifact(music_tests).step);
    test_step.dependOn(&b.addRunArtifact(barcode_tests).step);
    test_step.dependOn(&b.addRunArtifact(pcm_tests).step);
    test_step.dependOn(&b.addRunArtifact(medialib_tests).step);
    test_step.dependOn(&b.addRunArtifact(qr_tests).step);
    test_step.dependOn(&b.addRunArtifact(flash_tests).step);
    test_step.dependOn(&b.addRunArtifact(fft_tests).step);
    test_step.dependOn(&b.addRunArtifact(formant_tests).step);
    test_step.dependOn(&b.addRunArtifact(pitch_tests).step);
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = cli_module })).step);
    test_step.dependOn(&b.addRunArtifact(separate_tests).step);
    test_step.dependOn(&b.addRunArtifact(fingerprint_tests).step);
    test_step.dependOn(&b.addRunArtifact(composite_layout_tests).step);
    test_step.dependOn(&b.addRunArtifact(geo_tests).step);
    test_step.dependOn(&b.addRunArtifact(world_mesh_tests).step);
    test_step.dependOn(&b.addRunArtifact(font_tests).step);
    test_step.dependOn(&b.addRunArtifact(stroke_tests).step);
    test_step.dependOn(&b.addRunArtifact(world_board_tests).step);
    if (have_jolt) {
        const physics_tests = b.addTest(.{ .root_module = physicsModule(b, target, optimize, true) });
        test_step.dependOn(&b.addRunArtifact(physics_tests).step);
    }
    if (have_quickjs) {
        const script_tests = b.addTest(.{ .root_module = scriptModule(b, target, optimize, true) });
        test_step.dependOn(&b.addRunArtifact(script_tests).step);
    }
    if (have_miniaudio) {
        const audio_playback_tests = b.addTest(.{ .root_module = audioPlaybackModule(b, target, optimize, true) });
        test_step.dependOn(&b.addRunArtifact(audio_playback_tests).step);
    }
    // On apple hosts this runs the media shim's boundary-guard proof: a
    // deliberate throw behind the C surface must land as a status.
    const media_video_tests = b.addTest(.{ .root_module = mediaVideoModule(b, target, optimize, null) });
    test_step.dependOn(&b.addRunArtifact(media_video_tests).step);
    test_step.dependOn(&b.addRunArtifact(graph_tests).step);
    test_step.dependOn(&b.addRunArtifact(abi_tests).step);
    // The target-independent headless leak gate rides `zig build ci` on
    // every platform, so the session lifecycle proof runs where no GPU
    // or render stack exists, not only on the macOS conformance host.
    const lifecycle_proof_module = b.createModule(.{
        .root_source_file = b.path("harness/lifecycle_proof.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "abi", .module = abi_module }},
    });
    test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = lifecycle_proof_module })).step);
    // The same scenario as a standalone binary, so the scheduled leak lane
    // can wrap it in the platform malloc leak checker and watch the C and
    // C++ heaps the debug allocator in the test variant cannot see.
    const leak_scenario_exe = b.addExecutable(.{
        .name = "gosslens-leak-scenario",
        .root_module = b.createModule(.{
            .root_source_file = b.path("harness/leak_scenario.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "lifecycle_proof", .module = lifecycle_proof_module }},
        }),
    });
    _ = leak_scenario_exe;
    // The binary the scheduled native-heap lane runs is built further down,
    // against the REAL inference adapters rather than the stubs this module
    // graph carries: a lane watching a binary with no vendored tflite, no
    // beauty and no physics is watching a heap that is not linked in.
    leak_scenario_step = b.step("leak-scenario", "Build the lifecycle scenario for the native-heap leak lane, against the real vendored adapters");
    test_step.dependOn(&b.addRunArtifact(api_check_tests).step);
    test_step.dependOn(&b.addRunArtifact(abi_dump_tests).step);
    test_step.dependOn(&b.addRunArtifact(vendor_sync_tests).step);
    test_step.dependOn(&b.addRunArtifact(fetch_models_tests).step);
    test_step.dependOn(&b.addRunArtifact(lens_manifest_tests).step);
    test_step.dependOn(&b.addRunArtifact(lens_trigger_tests).step);
    test_step.dependOn(&b.addRunArtifact(lens_animation_tests).step);
    test_step.dependOn(&b.addRunArtifact(lens_runtime_tests).step);

    // Adapters compile against the vendored trees. Without them the rest of
    // the build still works, vendor-sync included; only the steps that need
    // a vendor fail, closed, naming the exact command.
    const have_cgltf = vendorHas(b, &.{".vendor/cgltf/cgltf.h"});
    const gltf_module: ?*std.Build.Module = if (have_cgltf)
        gltfModule(b, target, optimize, math_module)
    else blk: {
        const missing = b.addFail("gosslens: .vendor/cgltf missing, run zig build vendor-sync");
        test_step.dependOn(&missing.step);
        break :blk null;
    };
    if (gltf_module) |m| {
        const gltf_tests = b.addTest(.{ .root_module = m });
        test_step.dependOn(&b.addRunArtifact(gltf_tests).step);
    }

    // lodepng lives inside bimg's vendored tree (bgfx's own image
    // dependency); a lens asset decoder wants only this one file out of
    // it, not the rest of the render stack, so it gets its own probe
    // rather than riding on have_render_stack below. libyuv rides the
    // same probe because the image module is also the CPU conversion
    // authority.
    const have_image_stack = vendorHas(b, &.{ ".vendor/bimg/3rdparty/lodepng/lodepng.cpp", ".vendor/libyuv/include/libyuv.h" });
    const host_asset: ?AssetModules = if (have_image_stack) realAssetModules(b, target, optimize, gltf_module) else blk: {
        const missing = b.addFail("gosslens: .vendor/bimg or .vendor/libyuv missing, run zig build vendor-sync");
        test_step.dependOn(&missing.step);
        break :blk null;
    };
    if (host_asset) |am| {
        const image_tests = b.addTest(.{ .root_module = am.image });
        test_step.dependOn(&b.addRunArtifact(image_tests).step);
        const asset_tests = b.addTest(.{ .root_module = am.asset });
        test_step.dependOn(&b.addRunArtifact(asset_tests).step);

        lens_validator_module.addImport("image", am.image);
        lens_validator_module.addImport("gif", gifModule(b, target, optimize));
        lens_validator_module.link_libc = true;
        abi_module.addImport("image", am.image);
        abi_module.addImport("asset", am.asset);
        if (gltf_module) |gm| {
            lens_validator_module.addImport("gltf", gm);
            abi_module.addImport("gltf", gm);
        }
    }

    // The desktop harness draws through the real render stack. It exists
    // only where its vendors are synced and the host is supported.
    const have_render_stack = vendorHas(b, &.{ ".vendor/bx/src/amalgamated.cpp", ".vendor/bimg/src/image.cpp", ".vendor/bgfx/src/amalgamated.cpp", ".vendor/glfw/src/init.c" });
    const shaderc_exe = addShadercTool(b, optimize);
    const flatc_exe = addFlatcTool(b);

    // The CLI always validates shaders for real - that is the point of
    // the tool - so it unconditionally depends on shaderc.
    const lens_validator_options = b.addOptions();
    if (shaderc_exe) |tool| {
        lens_validator_options.addOptionPath("shaderc_path", tool.getEmittedBin());
    } else {
        lens_validator_options.addOption([]const u8, "shaderc_path", "");
    }
    lens_validator_options.addOption([]const u8, "shader_include_dir", ".vendor/bgfx/src");
    lens_validator_options.addOption([]const u8, "varyingdef_path", "lenses/shaders/varying.def.sc");
    lens_validator_module.addOptions("build_options", lens_validator_options);

    // The test suite's shaderc dependency is opt-in: shaderc is a full
    // C++ toolchain (spirv-tools/glslang/glsl-optimizer/spirv-cross)
    // built from source, and forcing that build into the default fast
    // `zig build test`/`zig build ci` path (used by every quick local
    // check and the hosted gates job's 15-minute budget) is what left
    // this exact spot broken once already - a cold hosted runner never
    // finished the build in time. -Dlens-shaders=true opts a slower,
    // separately-timed job into full coverage; the default path's
    // shader-compile-stage tests skip cleanly instead of forcing a cold
    // multi-toolchain build no other test in this suite needs.
    const lens_shader_tests_enabled = b.option(
        bool,
        "lens-shaders",
        "Build shaderc and run the lens validator's shader-compile-stage tests (slow on a cold cache)",
    ) orelse false;
    const lens_validator_test_module = b.createModule(.{
        .root_source_file = b.path("lenses/validator/main.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "manifest", .module = lens_manifest_module },
            .{ .name = "trigger", .module = lens_trigger_module },
            .{ .name = "compat", .module = zig_compat_module },
            .{ .name = "edit", .module = editModule(b, target, optimize, fftModule(b, target, optimize)) },
        },
    });
    const lens_test_options = b.addOptions();
    if (lens_shader_tests_enabled) {
        if (shaderc_exe) |tool| {
            lens_test_options.addOptionPath("shaderc_path", tool.getEmittedBin());
        } else {
            lens_test_options.addOption([]const u8, "shaderc_path", "");
        }
    } else {
        lens_test_options.addOption([]const u8, "shaderc_path", "");
    }
    lens_test_options.addOption([]const u8, "shader_include_dir", ".vendor/bgfx/src");
    lens_test_options.addOption([]const u8, "varyingdef_path", "lenses/shaders/varying.def.sc");
    lens_validator_test_module.addOptions("build_options", lens_test_options);
    if (host_asset) |am| {
        lens_validator_test_module.addImport("image", am.image);
        lens_validator_test_module.addImport("gif", gifModule(b, target, optimize));
        lens_validator_test_module.link_libc = true;
        if (gltf_module) |gm| lens_validator_test_module.addImport("gltf", gm);
    }
    const lens_validator_tests = b.addTest(.{ .root_module = lens_validator_test_module });
    test_step.dependOn(&b.addRunArtifact(lens_validator_tests).step);

    const have_inference_stack = vendorHas(b, &.{ ".vendor/litert/tflite/CMakeLists.txt", ".vendor/xnnpack/CMakeLists.txt", ".vendor/fft2d/fftsg2d.c", ".vendor/abseil/absl/base/config.h" });
    {
        const deps_step = b.step("inference-deps", "Build the inference runtime dependency libraries");
        if (have_inference_stack) {
            deps_step.dependOn(&b.addInstallArtifact(buildFft2dLib(b, target, optimize, null), .{}).step);
            if (flatc_exe) |flatc| {
                deps_step.dependOn(&b.addInstallArtifact(buildTfliteLib(b, target, optimize, flatc, null, null), .{}).step);
            }
            deps_step.dependOn(&b.addInstallArtifact(buildAbseilLib(b, target, optimize, null), .{}).step);
            deps_step.dependOn(&b.addInstallArtifact(buildCpuinfoLib(b, target, optimize, null), .{}).step);
            deps_step.dependOn(&b.addInstallArtifact(buildPthreadpoolLib(b, target, optimize, null), .{}).step);
            deps_step.dependOn(&b.addInstallArtifact(buildRuyLib(b, target, optimize, null), .{}).step);
            deps_step.dependOn(&b.addInstallArtifact(buildFarmhashLib(b, target, optimize, null), .{}).step);
            deps_step.dependOn(&b.addInstallArtifact(buildFlatbuffersLib(b, target, optimize, null), .{}).step);
            deps_step.dependOn(&b.addInstallArtifact(buildXnnpackLib(b, target, optimize, null, null), .{}).step);
        } else {
            deps_step.dependOn(&b.addFail("inference vendors are not synced; run: zig build vendor-sync").step);
        }
    }

    {
        const beauty_step = b.step("beauty-lib", "Build the beauty effects engine library");
        const gpupixel_present = vendorHas(b, &.{".vendor/gpupixel/src/CMakeLists.txt"});
        if (gpupixel_present) {
            beauty_step.dependOn(&b.addInstallArtifact(buildGpupixelLib(b, target, optimize, null), .{}).step);
            if (ndkSysroot(b)) |sysroot| {
                const android_target = b.resolveTargetQuery(.{
                    .cpu_arch = .aarch64,
                    .os_tag = .linux,
                    .abi = .android,
                    .android_api_level = android_api_level,
                });
                const libc_txt = androidLibcFile(b, "android-libc-beauty.txt", sysroot, "aarch64-linux-android");
                const beauty_android = buildGpupixelLib(b, android_target, optimize, libc_txt);
                addNdkPaths(b, beauty_android.root_module, sysroot, androidTriple(android_target.result.cpu.arch));
                beauty_step.dependOn(&b.addInstallArtifact(beauty_android, .{ .dest_dir = .{ .override = .{ .custom = "android-beauty" } } }).step);
            }
        } else {
            beauty_step.dependOn(&b.addFail("beauty engine vendor is not synced; run: zig build vendor-sync").step);
        }
    }

    // The tracking harness stands the face pipeline up on the host: model
    // bundle in, engines interrogated, decode exercised end to end.
    const tracking_step = b.step("tracking-harness", "Build and run the tracking harness (face pipeline on host)");
    // The editing benchmark: import, edit, seek and export, each measured
    // over the templates this build ships and held to a budget.
    const edit_bench_exe = b.addExecutable(.{
        .name = "gosslens-edit-bench",
        .root_module = b.createModule(.{
            .root_source_file = b.path("harness/edit_bench.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "abi", .module = abi_module }},
        }),
    });
    const edit_bench_run = b.addRunArtifact(edit_bench_exe);
    edit_bench_run.setCwd(b.path("."));
    b.step("edit-bench", "Measure import, edit, seek and export over the templates this build ships").dependOn(&edit_bench_run.step);

    const bench_step = b.step("bench", "Run every built-in tracker over the pinned dataset subsets and hold accuracy and latency to floors");
    if (have_inference_stack and flatc_exe != null) {
        const runtime_module = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/runtime.zig"),
            .target = target,
            .optimize = optimize,
        });
        runtime_module.link_libc = true;
        runtime_module.addImport("ml_delegate", b.createModule(.{ .root_source_file = b.path("core/tracking/ml_delegate.zig"), .target = target, .optimize = optimize }));
        runtime_module.addIncludePath(b.path(".vendor/litert"));
        attachC(b, runtime_module, "c", "adapters/tracking/runtime_c.h");
        // MediaPipe's segmentation models need a custom TFLite op the
        // stock interpreter can't resolve on its own (adapters/tracking/
        // transpose_conv_bias.zig) - built here rather than folded into
        // runtime.zig itself since it needs its own additional import
        // (segment.zig's pure math) runtime.zig has no reason to carry.
        const transpose_conv_bias_module = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/transpose_conv_bias.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "runtime", .module = runtime_module },
                .{ .name = "segment", .module = segment_module },
            },
        });
        transpose_conv_bias_module.link_libc = true;
        transpose_conv_bias_module.addIncludePath(b.path(".vendor/litert"));
        // No standalone test artifact here: a zig test binary talks to the
        // build runner over its own stdin/stdout (--listen=-), and TFLite's
        // C-level logging writes straight to that same stdout, corrupting
        // the protocol the instant a real model loads. Every other real
        // Engine.init in this repo already lives in library code or the
        // tracking-harness executable for the same reason - this custom
        // op's own end-to-end proof against the real model belongs there
        // too, wired in below as tracking_module's "transpose_conv_bias"
        // import.
        // The export layer instance under real tracking: the harness drives
        // the same goss_ surface an SDK uses, worker thread and all.
        const tracking_real_module = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/tracking.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "bundle", .module = bundle_module },
                .{ .name = "runtime", .module = runtime_module },
                .{ .name = "detector", .module = detector_module },
                .{ .name = "sampler", .module = sampler_module },
                .{ .name = "face", .module = face_module },
                .{ .name = "hand", .module = hand_core_module },
                .{ .name = "pose", .module = pose_core_module },
                .{ .name = "pet", .module = pet_core_module },
                .{ .name = "pet_face", .module = pet_face_core_module },
                .{ .name = "object", .module = object_core_module },
                .{ .name = "face_geometry", .module = face_geometry_core_module },
                .{ .name = "tracker", .module = tracker_module },
                .{ .name = "graph", .module = graph_module },
                .{ .name = "math", .module = math_module },
            },
        });
        const segmentation_core_module = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/segmentation_core.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "runtime", .module = runtime_module },
                .{ .name = "sampler", .module = sampler_module },
                .{ .name = "transpose_conv_bias", .module = transpose_conv_bias_module },
            },
        });
        const segmentation_module = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/segmentation.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "sampler", .module = sampler_module },
                .{ .name = "math", .module = math_module },
                .{ .name = "segmentation_core", .module = segmentation_core_module },
            },
        });
        const ml_tensor_module = mlTensorModule(b, target, optimize);
        const ml_engine_module = mlEngineModule(b, target, optimize, runtime_module);
        const ml_sample_module = mlSampleModule(b, target, optimize, sampler_module, ml_engine_module);
        const ml_infer_core_module = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/ml_infer_core.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "ml_engine", .module = ml_engine_module },
                .{ .name = "ml_sample", .module = ml_sample_module },
                .{ .name = "sampler", .module = sampler_module },
                .{ .name = "ml_tensor", .module = ml_tensor_module },
            },
        });
        const ml_infer_module = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/ml_infer.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "sampler", .module = sampler_module },
                .{ .name = "math", .module = math_module },
                .{ .name = "ml_tensor", .module = ml_tensor_module },
                .{ .name = "ml_infer_core", .module = ml_infer_core_module },
            },
        });
        const diffusion_module = diffusionModule(b, target, optimize, ml_engine_module, ml_sample_module, sampler_module, math_module, ml_tensor_module, false);
        const beauty_real_module = b.createModule(.{
            .root_source_file = b.path("adapters/beauty/beauty.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "face", .module = face_module },
                .{ .name = "face106", .module = face106_module },
            },
        });
        const abi_tracking_module = b.createModule(.{
            .root_source_file = b.path("core/abi/abi.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "graph", .module = graph_module },
                .{ .name = "math", .module = math_module },
                .{ .name = "render", .module = render_stub_module },
                .{ .name = "face", .module = face_module },
                .{ .name = "hand", .module = hand_core_module },
                .{ .name = "pose", .module = pose_core_module },
                .{ .name = "pet", .module = pet_core_module },
                .{ .name = "pet_face", .module = pet_face_core_module },
                .{ .name = "object", .module = object_core_module },
                .{ .name = "face_geometry", .module = face_geometry_core_module },
                .{ .name = "tracking", .module = tracking_real_module },
                .{ .name = "segmentation", .module = segmentation_module },
                .{ .name = "ml_infer", .module = ml_infer_module },
                // The engine imports this unconditionally, and of the five abi modules
                // here this was the one without it, so the tracking harness stopped
                // compiling the moment the text rail landed and no other lane said so.
                .{ .name = "text_infer", .module = textInferModule(b, target, optimize, ml_infer_module) },
                .{ .name = "diffusion", .module = diffusion_module },
                .{ .name = "manifest", .module = lens_manifest_module },
                .{ .name = "trigger", .module = lens_trigger_module },
                .{ .name = "runtime", .module = lens_runtime_module },
            },
        });
        abi_tracking_module.addImport("png", pngModule(b, target, optimize));
        abi_tracking_module.addImport("gif", gifModule(b, target, optimize));
        abi_tracking_module.addImport("jpeg", jpegModule(b, target, optimize));
        abi_tracking_module.addImport("color", colorModule(b, target, optimize));
        abi_tracking_module.addImport("media_recording", recordingModule(b, target, optimize, math_module, null));
        abi_tracking_module.addImport("media", mediaCoreModule(b, target, optimize, math_module));
        abi_tracking_module.addImport("perception", perceptionModule(b, target, optimize));
        abi_tracking_module.addImport("safety", safetyModule(b, target, optimize));
        abi_tracking_module.addImport("spatial", spatialModule(b, target, optimize, math_module));
        abi_tracking_module.addImport("fx_host", fxHostModule(b, target, optimize));
        abi_tracking_module.addImport("navmesh", navmeshModule(b, target, optimize));
        abi_tracking_module.addImport("text", textModule(b, target, optimize));
        abi_tracking_module.addImport("memory", memoryModule(b, target, optimize));
        abi_tracking_module.addImport("screen", screenModule(b, target, optimize));
        abi_tracking_module.addImport("screen_capture", screenCaptureModule(b, target, optimize));
        abi_tracking_module.addImport("media_video", mediaVideoModule(b, target, optimize, null));
        abi_tracking_module.addImport("photo", photoModule(b, target, optimize, null));
        const fft_abi_tracking_module = fftModule(b, target, optimize);
        abi_tracking_module.addImport("audio_analysis", audioAnalysisModule(b, target, optimize, fft_abi_tracking_module));
        abi_tracking_module.addImport("audio_mix", audioMixModule(b, target, optimize));
        abi_tracking_module.addImport("sfx", sfxModule(b, target, optimize));
        abi_tracking_module.addImport("music", musicModule(b, target, optimize));
        abi_tracking_module.addImport("barcode", barcodeModule(b, target, optimize));
        abi_tracking_module.addImport("medialib", medialibModule(b, target, optimize));
        abi_tracking_module.addImport("archive", bundle_module);
        abi_tracking_module.addImport("edit", editModule(b, target, optimize, fft_abi_tracking_module));
        abi_tracking_module.addImport("qr", qrModule(b, target, optimize));
        abi_tracking_module.addImport("flash", flashModule(b, target, optimize));
        abi_tracking_module.addImport("formant", formantModule(b, target, optimize, fft_abi_tracking_module));
        abi_tracking_module.addImport("voice_convert", voiceConvertModule(b, target, optimize));
        abi_tracking_module.addImport("identity_face", identityFaceModule(b, target, optimize));
        abi_tracking_module.addImport("wardrobe_transfer", wardrobeTransferModule(b, target, optimize));
        abi_tracking_module.addImport("instance_matte", instanceMatteModule(b, target, optimize));
        abi_tracking_module.addImport("pitch", pitchModule(b, target, optimize));
        abi_tracking_module.addImport("separate", separateModule(b, target, optimize, fft_abi_tracking_module));
        abi_tracking_module.addImport("fingerprint", fingerprintModule(b, target, optimize, fft_abi_tracking_module));
        abi_tracking_module.addImport("layout", compositeLayoutModule(b, target, optimize));
        abi_tracking_module.addImport("geo", geoModule(b, target, optimize));
        abi_tracking_module.addImport("world_mesh", worldMeshModule(b, target, optimize));
        abi_tracking_module.addImport("font", fontModule(b, target, optimize));
        abi_tracking_module.addImport("stroke", strokeModule(b, target, optimize));
        abi_tracking_module.addImport("world_board", worldBoardModule(b, target, optimize));
        abi_tracking_module.addImport("physics", physicsModule(b, target, optimize, have_jolt));
        abi_tracking_module.addImport("script", scriptModule(b, target, optimize, have_quickjs));
        abi_tracking_module.addImport("gesture", gestureModule(b, target, optimize));
        abi_tracking_module.addImport("audio_playback", audioPlaybackModule(b, target, optimize, have_miniaudio));
        abi_tracking_module.addImport("particles", particlesModule(b, target, optimize));
        abi_tracking_module.addImport("sph", sphModule(b, target, optimize));
        abi_tracking_module.addImport("face106", face106_module);
        if (target.result.os.tag == .macos) {
            abi_tracking_module.addImport("beauty", beauty_real_module);
        } else {
            abi_tracking_module.addImport("beauty", beautyStubModule(b, target, optimize, face_module));
        }
        if (host_asset) |am| {
            abi_tracking_module.addImport("image", am.image);
            abi_tracking_module.addImport("asset", am.asset);
            if (gltf_module) |gm| abi_tracking_module.addImport("gltf", gm);
        }
        const tracking_module = b.createModule(.{
            .root_source_file = b.path("harness/tracking.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "bundle", .module = bundle_module },
                .{ .name = "runtime", .module = runtime_module },
                .{ .name = "detector", .module = detector_module },
                .{ .name = "sampler", .module = sampler_module },
                .{ .name = "face", .module = face_module },
                .{ .name = "hand", .module = hand_core_module },
                .{ .name = "pose", .module = pose_core_module },
                .{ .name = "pet", .module = pet_core_module },
                .{ .name = "pet_face", .module = pet_face_core_module },
                .{ .name = "object", .module = object_core_module },
                .{ .name = "face_geometry", .module = face_geometry_core_module },
                .{ .name = "tracker", .module = tracker_module },
                .{ .name = "math", .module = math_module },
                .{ .name = "abi", .module = abi_tracking_module },
                .{ .name = "face106", .module = face106_module },
                .{ .name = "segmentation", .module = segmentation_module },
                .{ .name = "ml_infer", .module = ml_infer_module },
                .{ .name = "diffusion", .module = diffusion_module },
            },
        });
        if (host_asset) |am| tracking_module.addImport("image", am.image);
        addHostInferenceLibs(b, tracking_module, target, optimize, flatc_exe.?);
        const tracking_exe = b.addExecutable(.{ .name = "tracking_harness", .root_module = tracking_module });
        const run_tracking = b.addRunArtifact(tracking_exe);
        run_tracking.setCwd(b.path("."));
        tracking_step.dependOn(&run_tracking.step);

        // The tracking benchmark lane: every built-in tracker over the pinned
        // dataset subsets through the public ABI, scored and timed against floors.
        const bench_module = b.createModule(.{
            .root_source_file = b.path("harness/bench.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "bundle", .module = bundle_module },
                .{ .name = "sampler", .module = sampler_module },
                .{ .name = "abi", .module = abi_tracking_module },
                .{ .name = "tracking", .module = tracking_real_module },
            },
        });
        if (host_asset) |am| bench_module.addImport("image", am.image);
        bench_module.addIncludePath(b.path(".vendor/gpupixel/third_party/stb/include/stb"));
        attachC(b, bench_module, "stb", "harness/stb_c.h");
        addHostInferenceLibs(b, bench_module, target, optimize, flatc_exe.?);
        const bench_exe = b.addExecutable(.{ .name = "gosslens-bench", .root_module = bench_module });
        const run_bench = b.addRunArtifact(bench_exe);
        run_bench.setCwd(b.path("."));
        bench_step.dependOn(&run_bench.step);

        // The MCP server on the real tracking abi, with the inference libraries a
        // tracker needs linked in, and its proof driving every declared tool.
        const mcp_module = b.createModule(.{
            .root_source_file = b.path("tools/mcp/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "abi", .module = abi_tracking_module },
                .{ .name = "wav", .module = wavModule(b, target, optimize) },
            },
        });
        addHostInferenceLibs(b, mcp_module, target, optimize, flatc_exe.?);
        const mcp = b.addExecutable(.{ .name = "gosslens-mcp", .root_module = mcp_module });
        b.installArtifact(mcp);
        const run_mcp = b.addRunArtifact(mcp);
        mcp_step.dependOn(&run_mcp.step);
        const mcp_proof = b.addExecutable(.{
            .name = "mcp-proof",
            .root_module = b.createModule(.{
                .root_source_file = b.path("tools/mcp_proof.zig"),
                .target = target,
                .optimize = .debug,
            }),
        });
        const run_mcp_proof = b.addRunArtifact(mcp_proof);
        run_mcp_proof.setCwd(b.path("."));
        run_mcp_proof.addArtifactArg(mcp);
        mcp_proof_step.dependOn(&run_mcp_proof.step);

        // The server C SDK: the same abi the harness and the MCP server run on,
        // packaged as a library. The shared object folds the inference runtime
        // in, so a cgo or C host links -lgosslens alone and tracks faces headless.
        const c_tracking_optimize = shipOptimize(b, optimize);
        const c_tracking_root = b.createModule(.{
            .root_source_file = b.path("sdk/c/tracking_root.zig"),
            .target = target,
            .optimize = c_tracking_optimize,
            .imports = &.{.{ .name = "abi", .module = abi_tracking_module }},
        });
        addHostInferenceLibs(b, c_tracking_root, target, c_tracking_optimize, flatc_exe.?);
        // Only this root. stripShipped walks a module's imports, and these are
        // the shared abi, safety and image modules the debug test binaries also
        // compile against, where setting strip crashed the compiler.
        c_tracking_root.strip = true;
        const c_tracking_shared = b.addLibrary(.{ .name = "gosslens", .linkage = .dynamic, .root_module = c_tracking_root });
        const c_tracking_static = b.addLibrary(.{ .name = "gosslens", .linkage = .static, .root_module = c_tracking_root });
        c_tracking_step.dependOn(&b.addInstallArtifact(c_tracking_shared, .{ .dest_dir = .{ .override = .{ .custom = "c-tracking/lib" } } }).step);
        // A shared object folds its dependencies in; a static one does not, so
        // the archive alone left a host linking fully static with nothing to
        // link. The staged archive is every archive the library needs, flat.
        const folded = foldArchives(b, c_tracking_static);
        c_tracking_step.dependOn(&b.addInstallFileWithDir(folded, .{ .custom = "c-tracking/lib" }, "libgosslens.a").step);
        // The archive is only useful if a consumer can link it, and a symbol
        // count cannot tell. This links one and runs it, so a release never
        // attaches an archive a host would find hollow.
        const link_check_mod = b.createModule(.{ .target = target, .optimize = optimize });
        link_check_mod.addCSourceFile(.{ .file = b.path("sdk/c/link_check.c"), .flags = &.{ "-std=c11", "-fno-sanitize=undefined" } });
        link_check_mod.addIncludePath(b.path("include"));
        link_check_mod.addObjectFile(folded);
        link_check_mod.link_libc = true;
        link_check_mod.link_libcpp = true;
        addEngineSystemLibs(b, link_check_mod, target);
        const link_check = b.addExecutable(.{ .name = "goss-link-check", .root_module = link_check_mod });
        const run_link_check = b.addRunArtifact(link_check);
        run_link_check.expectExitCode(0);
        // Cross builds stage the same archive for a host that cannot run here,
        // and linking it is the half of this that still proves something.
        run_link_check.skip_foreign_checks = true;
        c_tracking_step.dependOn(&run_link_check.step);
        c_tracking_step.dependOn(&b.addInstallFileWithDir(b.path("include/gosslens.h"), .{ .custom = "c-tracking/include" }, "gosslens.h").step);
        ci_step.dependOn(c_tracking_step);

        // The native-heap lane's binary, on the same real adapters: the lifecycle
        // scenario over an abi that carries live tflite inference, segmentation,
        // the ml rail, physics, the script runtime and the audio mixer, so the
        // heaps the zig allocators cannot see are actually present to leak.
        const leak_lifecycle_module = b.createModule(.{
            .root_source_file = b.path("harness/lifecycle_proof.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "abi", .module = abi_tracking_module }},
        });
        const real_leak_module = b.createModule(.{
            .root_source_file = b.path("harness/leak_scenario.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "lifecycle_proof", .module = leak_lifecycle_module }},
        });
        addHostInferenceLibs(b, real_leak_module, target, optimize, flatc_exe.?);
        if (host_asset) |am| real_leak_module.addImport("image", am.image);
        const real_leak_exe = b.addExecutable(.{ .name = "gosslens-leak-scenario", .root_module = real_leak_module });
        if (asan_runtime_dir) |dir| linkAsanThroughStub(b, real_leak_exe, target, optimize, dir);
        leak_scenario_step.dependOn(&b.addInstallArtifact(real_leak_exe, .{}).step);
        // No test artifact on the lifecycle module: it drives the real inference
        // stack, and a zig test binary's stdout is the build-runner protocol that
        // TFLite's own logging corrupts. The executable above is the proof, run
        // under the platform leak checker and the sanitizer by the leak lane.
    } else {
        tracking_step.dependOn(&b.addFail("inference vendors are not synced; run: zig build vendor-sync").step);
        bench_step.dependOn(&b.addFail("inference vendors are not synced; run: zig build vendor-sync").step);
        mcp_step.dependOn(&b.addFail("inference vendors are not synced; run: zig build vendor-sync").step);
        c_tracking_step.dependOn(&b.addFail("c-tracking needs the vendored inference stack; run zig build vendor-sync").step);
        mcp_proof_step.dependOn(&b.addFail("inference vendors are not synced; run: zig build vendor-sync").step);
    }

    // The web tracking module: the same pipeline compiled to a wasi module
    // the TS SDK runs inside a worker, synchronous per frame.
    const tracking_wasm_step = b.step("tracking-wasm", "Build the web tracking module (wasm32-wasi)");
    if (have_inference_stack and flatc_exe != null) {
        // Plain SIMD only: relaxed SIMD is a module one browser engine
        // refuses to parse at all, which locked that whole engine out of the
        // web build. The kernel configs select at compile time accordingly.
        const wasi_target = b.resolveTargetQuery(.{
            .cpu_arch = .wasm32,
            .os_tag = .wasi,
            .cpu_features_add = std.Target.wasm.featureSet(&.{.simd128}),
        });
        // Small mode: the web pays for bytes before it pays for cycles, and
        // the kernels keep their own inner-loop structure either way.
        const wasi_optimize: std.builtin.OptimizeMode = .small;
        const cores_wasi = trackingCoreModules(b, wasi_target, wasi_optimize, b.createModule(.{
            .root_source_file = b.path("core/math/math.zig"),
            .target = wasi_target,
            .optimize = wasi_optimize,
        }));
        const runtime_wasi = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/runtime.zig"),
            .target = wasi_target,
            .optimize = wasi_optimize,
        });
        runtime_wasi.link_libc = true;
        runtime_wasi.addImport("ml_delegate", b.createModule(.{ .root_source_file = b.path("core/tracking/ml_delegate.zig"), .target = wasi_target, .optimize = wasi_optimize }));
        runtime_wasi.addIncludePath(b.path(".vendor/litert"));
        attachC(b, runtime_wasi, "c", "adapters/tracking/runtime_c.h");
        // The segmentation core the web module drives directly: runtime,
        // sampler, and the custom upsample op the segmenters need.
        const segment_wasi = b.createModule(.{
            .root_source_file = b.path("core/tracking/segment.zig"),
            .target = wasi_target,
            .optimize = wasi_optimize,
        });
        const transpose_conv_bias_wasi = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/transpose_conv_bias.zig"),
            .target = wasi_target,
            .optimize = wasi_optimize,
            .imports = &.{
                .{ .name = "runtime", .module = runtime_wasi },
                .{ .name = "segment", .module = segment_wasi },
            },
        });
        transpose_conv_bias_wasi.link_libc = true;
        transpose_conv_bias_wasi.addIncludePath(b.path(".vendor/litert"));
        const segmentation_core_wasi = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/segmentation_core.zig"),
            .target = wasi_target,
            .optimize = wasi_optimize,
            .imports = &.{
                .{ .name = "runtime", .module = runtime_wasi },
                .{ .name = "sampler", .module = cores_wasi.sampler },
                .{ .name = "transpose_conv_bias", .module = transpose_conv_bias_wasi },
            },
        });
        // The pose and hand inference cores the host and android workers run,
        // built for wasi so the web module drives the same code rather than its
        // own copy of each pipeline.
        const graph_wasi_cores = b.createModule(.{
            .root_source_file = b.path("core/graph/graph.zig"),
            .target = wasi_target,
            .optimize = wasi_optimize,
        });
        const pose_core_wasi = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/pose_core.zig"),
            .target = wasi_target,
            .optimize = wasi_optimize,
            .imports = &.{
                .{ .name = "bundle", .module = cores_wasi.bundle },
                .{ .name = "runtime", .module = runtime_wasi },
                .{ .name = "detector", .module = cores_wasi.detector },
                .{ .name = "sampler", .module = cores_wasi.sampler },
                .{ .name = "pose", .module = cores_wasi.pose },
                .{ .name = "graph", .module = graph_wasi_cores },
            },
        });
        const pet_core_wasi = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/pet_core.zig"),
            .target = wasi_target,
            .optimize = wasi_optimize,
            .imports = &.{
                .{ .name = "runtime", .module = runtime_wasi },
                .{ .name = "sampler", .module = cores_wasi.sampler },
                .{ .name = "pet", .module = cores_wasi.pet },
                .{ .name = "pet_face", .module = cores_wasi.pet_face },
                .{ .name = "pet_face", .module = cores_wasi.pet_face },
                .{ .name = "graph", .module = graph_wasi_cores },
            },
        });
        const object_core_wasi = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/object_core.zig"),
            .target = wasi_target,
            .optimize = wasi_optimize,
            .imports = &.{
                .{ .name = "runtime", .module = runtime_wasi },
                .{ .name = "sampler", .module = cores_wasi.sampler },
                .{ .name = "pet", .module = cores_wasi.pet },
                .{ .name = "object", .module = cores_wasi.object },
                .{ .name = "graph", .module = graph_wasi_cores },
            },
        });
        const hand_core_wasi = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/hand_core.zig"),
            .target = wasi_target,
            .optimize = wasi_optimize,
            .imports = &.{
                .{ .name = "bundle", .module = cores_wasi.bundle },
                .{ .name = "runtime", .module = runtime_wasi },
                .{ .name = "detector", .module = cores_wasi.detector },
                .{ .name = "sampler", .module = cores_wasi.sampler },
                .{ .name = "hand", .module = cores_wasi.hand },
                .{ .name = "graph", .module = graph_wasi_cores },
            },
        });
        const exports_wasi = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/wasm_exports.zig"),
            .target = wasi_target,
            .optimize = wasi_optimize,
            .imports = &.{
                .{ .name = "bundle", .module = cores_wasi.bundle },
                .{ .name = "runtime", .module = runtime_wasi },
                .{ .name = "detector", .module = cores_wasi.detector },
                .{ .name = "sampler", .module = cores_wasi.sampler },
                .{ .name = "face", .module = cores_wasi.face },
                .{ .name = "tracker", .module = cores_wasi.tracker },
                .{ .name = "pose", .module = cores_wasi.pose },
                .{ .name = "hand", .module = cores_wasi.hand },
                .{ .name = "segmentation_core", .module = segmentation_core_wasi },
                .{ .name = "pose_core", .module = pose_core_wasi },
                .{ .name = "pet_core", .module = pet_core_wasi },
                .{ .name = "pet", .module = cores_wasi.pet },
                .{ .name = "pet_face", .module = cores_wasi.pet_face },
                .{ .name = "pet_face", .module = cores_wasi.pet_face },
                .{ .name = "object_core", .module = object_core_wasi },
                .{ .name = "object", .module = cores_wasi.object },
                .{ .name = "hand_core", .module = hand_core_wasi },
            },
        });
        exports_wasi.linkLibrary(buildTfliteLib(b, wasi_target, wasi_optimize, flatc_exe.?, null, null));
        exports_wasi.linkLibrary(buildXnnpackLib(b, wasi_target, wasi_optimize, null, null));
        exports_wasi.linkLibrary(buildAbseilLib(b, wasi_target, wasi_optimize, null));
        exports_wasi.linkLibrary(buildRuyLib(b, wasi_target, wasi_optimize, null));
        exports_wasi.linkLibrary(buildFarmhashLib(b, wasi_target, wasi_optimize, null));
        exports_wasi.linkLibrary(buildFlatbuffersLib(b, wasi_target, wasi_optimize, null));
        exports_wasi.linkLibrary(buildFft2dLib(b, wasi_target, wasi_optimize, null));
        exports_wasi.linkLibrary(buildPthreadpoolLib(b, wasi_target, wasi_optimize, null));
        const tracking_wasm = b.addExecutable(.{ .name = "gosslens_tracking", .root_module = exports_wasi });
        tracking_wasm.entry = .disabled;
        tracking_wasm.rdynamic = true;
        tracking_wasm_step.dependOn(&b.addInstallArtifact(tracking_wasm, .{ .dest_dir = .{ .override = .{ .custom = "wasm" } } }).step);
    } else {
        tracking_wasm_step.dependOn(&b.addFail("inference vendors are not synced; run: zig build vendor-sync").step);
    }
    const ship = shipOptimize(b, optimize);
    addIosStep(b, ship, shaderc_exe, flatc_exe);
    addIosSimulatorStep(b, ship, shaderc_exe, flatc_exe);
    addIosSimulatorX86Step(b, ship, shaderc_exe, flatc_exe);
    addAndroidStep(b, ship, shaderc_exe, flatc_exe);

    // Separate from wasm_step: needs the opt-in emscripten vendors most builds never touch.
    const wasm_bgfx_smoke_step = b.step("wasm-bgfx-smoke", "Compile+link bgfx's real GL backend for wasm32-emscripten (needs emscripten vendors synced)");
    addWasmBgfxSmokeStep(b, wasm_bgfx_smoke_step);

    // Separate again from wasm-bgfx-smoke: a separate renderer backend
    // (BGFX_CONFIG_RENDERER_WEBGPU), kept off addBgfxWasmObjects's
    // shared cxx_flags/link args so the GLES-based production
    // wasm-emscripten step below can't regress if this one's own
    // recipe ever needs to change.
    const wasm_webgpu_smoke_step = b.step("wasm-webgpu-smoke", "Compile+link bgfx's real WebGPU backend for wasm32-emscripten (needs emscripten vendors synced)");
    addWasmWebgpuSmokeStep(b, wasm_webgpu_smoke_step);

    const wasm_emscripten_core_smoke_step = b.step("wasm-emscripten-core-smoke", "Compile+link render.zig itself for wasm32-emscripten against real bgfx (needs emscripten vendors synced)");
    addWasmEmscriptenCoreSmokeStep(b, wasm_emscripten_core_smoke_step, shaderc_exe, false);
    // The decisive end-to-end WGSL/WebGPU proof target: same render.zig,
    // same shader toolchain, bgfx compiled with WebGPU + Asyncify - real
    // composited draw through goss_core_smoke_render_frame, not just init.
    const wasm_emscripten_core_smoke_webgpu_step = b.step("wasm-emscripten-core-smoke-webgpu", "Compile+link render.zig for wasm32-emscripten against real bgfx WebGPU, render one real composited frame (needs emscripten vendors synced)");
    addWasmEmscriptenCoreSmokeStep(b, wasm_emscripten_core_smoke_webgpu_step, shaderc_exe, true);

    // The web core: the same export layer compiled to wasm32 with every goss_
    // symbol visible to the embedder.
    const wasm_step = b.step("wasm", "Build the gosslens core for the web");
    {
        const wasm_target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding });
        const math_wasm = b.createModule(.{ .root_source_file = b.path("core/math/math.zig"), .target = wasm_target, .optimize = .small });
        const graph_wasm = b.createModule(.{ .root_source_file = b.path("core/graph/graph.zig"), .target = wasm_target, .optimize = .small });
        const render_wasm = b.createModule(.{
            .root_source_file = b.path("adapters/bgfx/render_stub.zig"),
            .target = wasm_target,
            .optimize = .small,
            .imports = &.{.{ .name = "math", .module = math_wasm }},
        });
        const abi_wasm = b.createModule(.{
            .root_source_file = b.path("core/abi/abi.zig"),
            .target = wasm_target,
            .optimize = .small,
            .imports = &.{
                .{ .name = "graph", .module = graph_wasm },
                .{ .name = "math", .module = math_wasm },
                .{ .name = "render", .module = render_wasm },
            },
        });
        const tracking_cores_wasm = trackingCoreModules(b, wasm_target, .small, math_wasm);
        abi_wasm.addImport("face", tracking_cores_wasm.face);
        abi_wasm.addImport("hand", tracking_cores_wasm.hand);
        abi_wasm.addImport("pose", tracking_cores_wasm.pose);
        abi_wasm.addImport("pet", tracking_cores_wasm.pet);
        abi_wasm.addImport("pet_face", tracking_cores_wasm.pet_face);
        abi_wasm.addImport("object", tracking_cores_wasm.object);
        abi_wasm.addImport("face_geometry", tracking_cores_wasm.face_geometry);
        abi_wasm.addImport("png", pngModule(b, wasm_target, .small));
        abi_wasm.addImport("gif", gifModule(b, wasm_target, .small));
        abi_wasm.addImport("jpeg", jpegModule(b, wasm_target, .small));
        abi_wasm.addImport("color", colorModule(b, wasm_target, .small));
        abi_wasm.addImport("media_recording", recordingModule(b, wasm_target, .small, math_wasm, null));
        abi_wasm.addImport("media", mediaCoreModule(b, wasm_target, .small, math_wasm));
        abi_wasm.addImport("perception", perceptionModule(b, wasm_target, .small));
        abi_wasm.addImport("safety", safetyModule(b, wasm_target, .small));
        abi_wasm.addImport("spatial", spatialModule(b, wasm_target, .small, math_wasm));
        abi_wasm.addImport("fx_host", fxHostModule(b, wasm_target, .small));
        abi_wasm.addImport("navmesh", navmeshModule(b, wasm_target, .small));
        abi_wasm.addImport("text", textModule(b, wasm_target, .small));
        abi_wasm.addImport("memory", memoryModule(b, wasm_target, .small));
        abi_wasm.addImport("screen", screenModule(b, wasm_target, .small));
        abi_wasm.addImport("screen_capture", screenCaptureModule(b, wasm_target, .small));
        abi_wasm.addImport("media_video", mediaVideoModule(b, wasm_target, .small, null));
        abi_wasm.addImport("photo", photoModule(b, wasm_target, .small, null));
        const fft_abi_wasm = fftModule(b, wasm_target, .small);
        abi_wasm.addImport("audio_analysis", audioAnalysisModule(b, wasm_target, .small, fft_abi_wasm));
        abi_wasm.addImport("audio_mix", audioMixModule(b, wasm_target, .small));
        abi_wasm.addImport("sfx", sfxModule(b, wasm_target, .small));
        abi_wasm.addImport("music", musicModule(b, wasm_target, .small));
        abi_wasm.addImport("barcode", barcodeModule(b, wasm_target, .small));
        abi_wasm.addImport("medialib", medialibModule(b, wasm_target, .small));
        abi_wasm.addImport("archive", b.createModule(.{ .root_source_file = b.path("core/tracking/bundle.zig"), .target = wasm_target, .optimize = .small }));
        abi_wasm.addImport("edit", editModule(b, wasm_target, .small, fft_abi_wasm));
        abi_wasm.addImport("qr", qrModule(b, wasm_target, .small));
        abi_wasm.addImport("flash", flashModule(b, wasm_target, .small));
        abi_wasm.addImport("formant", formantModule(b, wasm_target, .small, fft_abi_wasm));
        abi_wasm.addImport("voice_convert", voiceConvertModule(b, wasm_target, .small));
        abi_wasm.addImport("identity_face", identityFaceModule(b, wasm_target, .small));
        abi_wasm.addImport("wardrobe_transfer", wardrobeTransferModule(b, wasm_target, .small));
        abi_wasm.addImport("instance_matte", instanceMatteModule(b, wasm_target, .small));
        abi_wasm.addImport("pitch", pitchModule(b, wasm_target, .small));
        abi_wasm.addImport("separate", separateModule(b, wasm_target, .small, fft_abi_wasm));
        abi_wasm.addImport("fingerprint", fingerprintModule(b, wasm_target, .small, fft_abi_wasm));
        abi_wasm.addImport("layout", compositeLayoutModule(b, wasm_target, .small));
        abi_wasm.addImport("geo", geoModule(b, wasm_target, .small));
        abi_wasm.addImport("world_mesh", worldMeshModule(b, wasm_target, .small));
        abi_wasm.addImport("font", fontModule(b, wasm_target, .small));
        abi_wasm.addImport("stroke", strokeModule(b, wasm_target, .small));
        abi_wasm.addImport("world_board", worldBoardModule(b, wasm_target, .small));
        abi_wasm.addImport("physics", physicsModule(b, wasm_target, .small, false));
        abi_wasm.addImport("script", scriptModule(b, wasm_target, .small, false));
        abi_wasm.addImport("gesture", gestureModule(b, wasm_target, .small));
        abi_wasm.addImport("audio_playback", audioPlaybackModule(b, wasm_target, .small, false));
        abi_wasm.addImport("particles", particlesModule(b, wasm_target, .small));
        abi_wasm.addImport("sph", sphModule(b, wasm_target, .small));
        abi_wasm.addImport("face106", b.createModule(.{
            .root_source_file = b.path("core/tracking/face106.zig"),
            .target = wasm_target,
            .optimize = .small,
            .imports = &.{.{ .name = "face", .module = tracking_cores_wasm.face }},
        }));
        abi_wasm.addImport("tracking", trackingStubModule(b, wasm_target, .small, tracking_cores_wasm.face, tracking_cores_wasm.hand, tracking_cores_wasm.pose, tracking_cores_wasm.pet, tracking_cores_wasm.pet_face, tracking_cores_wasm.object, math_wasm));
        abi_wasm.addImport("segmentation", segmentationStubModule(b, wasm_target, .small, math_wasm));
        const stub_ml_tensor_wasm = mlTensorModule(b, wasm_target, .small);
        const sync_chain_wasm = syncMlChain(b, wasm_target, .small, tracking_cores_wasm.sampler);
        {
            const wasm_ml_infer = mlInferSyncModule(b, wasm_target, .small, math_wasm, stub_ml_tensor_wasm, tracking_cores_wasm.sampler, sync_chain_wasm);
            abi_wasm.addImport("ml_infer", wasm_ml_infer);
            abi_wasm.addImport("text_infer", textInferModule(b, wasm_target, .small, wasm_ml_infer));
        }
        abi_wasm.addImport("diffusion", diffusionModule(b, wasm_target, .small, sync_chain_wasm.engine, sync_chain_wasm.sample, tracking_cores_wasm.sampler, math_wasm, stub_ml_tensor_wasm, true));
        abi_wasm.addImport("beauty", beautyStubModule(b, wasm_target, .small, tracking_cores_wasm.face));
        const lens_manifest_wasm = b.createModule(.{
            .root_source_file = b.path("core/lens/manifest.zig"),
            .target = wasm_target,
            .optimize = .small,
        });
        lens_manifest_wasm.addImport("material", materialModule(b, wasm_target, .small));
        const lens_trigger_wasm = b.createModule(.{
            .root_source_file = b.path("core/lens/trigger.zig"),
            .target = wasm_target,
            .optimize = .small,
            .imports = &.{ .{ .name = "face", .module = tracking_cores_wasm.face }, .{ .name = "hand", .module = tracking_cores_wasm.hand }, .{ .name = "pose", .module = tracking_cores_wasm.pose }, .{ .name = "pet", .module = tracking_cores_wasm.pet }, .{ .name = "object", .module = tracking_cores_wasm.object } },
        });
        const lens_animation_wasm = b.createModule(.{
            .root_source_file = b.path("core/lens/animation.zig"),
            .target = wasm_target,
            .optimize = .small,
        });
        const lens_runtime_wasm = b.createModule(.{
            .root_source_file = b.path("core/lens/runtime.zig"),
            .target = wasm_target,
            .optimize = .small,
            .imports = &.{
                .{ .name = "graph", .module = graph_wasm },
                .{ .name = "manifest", .module = lens_manifest_wasm },
                .{ .name = "trigger", .module = lens_trigger_wasm },
                .{ .name = "animation", .module = lens_animation_wasm },
                .{ .name = "face", .module = tracking_cores_wasm.face },
            },
        });
        abi_wasm.addImport("manifest", lens_manifest_wasm);
        abi_wasm.addImport("trigger", lens_trigger_wasm);
        lens_runtime_wasm.addImport("logic", logicModule(b, wasm_target, .small, lens_trigger_wasm));
        abi_wasm.addImport("runtime", lens_runtime_wasm);
        // Neither libc nor real threads exist for wasm32-freestanding -
        // the same reason directory-based lens activation already
        // refuses there (defaultIo's std.Io.Threaded can't even be
        // typed for this target). An asset loader needs both, so it
        // gets the same stub treatment as tracking/beauty above.
        const image_wasm = imageStubModule(b, wasm_target, .small);
        abi_wasm.addImport("image", image_wasm);
        const gltf_stub_wasm = gltfStubModule(b, wasm_target, .small, math_wasm);
        abi_wasm.addImport("asset", assetStubModule(b, wasm_target, .small, image_wasm, gltf_stub_wasm));
        abi_wasm.addImport("gltf", gltf_stub_wasm);
        const gosslens_wasm = b.addExecutable(.{ .name = "gosslens", .root_module = abi_wasm });
        gosslens_wasm.entry = .disabled;
        gosslens_wasm.rdynamic = true;
        wasm_step.dependOn(&b.addInstallArtifact(gosslens_wasm, .{ .dest_dir = .{ .override = .{ .custom = "wasm" } } }).step);
    }
    // The wasm core rides the local gate so a stub that drifts out of lockstep
    // with the real gltf/asset signatures fails here, not on the web later.
    ci_step.dependOn(wasm_step);

    // The render-capable half of the web core, real bgfx underneath
    // instead of render_stub.zig - separate from wasm_step above (which
    // stays as-is until the TS SDK actually points at this one)
    // rather than replacing it outright. tracking/segmentation/beauty/
    // image/asset stay the same stubs wasm_step already uses - gpupixel
    // still isn't ported to web, and the effects this step renders
    // (beauty.face, beauty.reshape) need none of them.
    //
    // Two separate artifacts, not one build with a runtime toggle:
    // -sASYNCIFY=1 (required for WebGPU's async adapter/device request)
    // instruments the whole per-frame render/submit path, not just
    // init, so a WebGL2-only user shouldn't pay for it. wasm-emscripten
    // below is unchanged; wasm-emscripten-webgpu is the new artifact
    // the TS SDK fetches only after confirming a
    // real WebGPU adapter.
    const wasm_emscripten_step = b.step("wasm-emscripten", "Build the gosslens core for the web with a real bgfx renderer (needs emscripten vendors synced)");
    addWasmEmscriptenStep(b, wasm_emscripten_step, shaderc_exe, false);
    const wasm_emscripten_webgpu_step = b.step("wasm-emscripten-webgpu", "Build the gosslens core for the web with bgfx's real WebGPU renderer + Asyncify (needs emscripten vendors synced)");
    addWasmEmscriptenStep(b, wasm_emscripten_webgpu_step, shaderc_exe, true);

    const harness_step = b.step("harness", "Build and run the desktop harness (draws through the graph on screen)");
    const conformance_step = b.step("conformance", "Run a reference lens through the real ABI twice and prove bit-stable output");
    // The proofs activate packages from every catalogue by name, so a fresh
    // checkout packages them all first rather than failing to find one.
    conformance_step.dependOn(lens_package_reference_step);
    conformance_step.dependOn(wardrobe_package_step);
    conformance_step.dependOn(character_package_step);
    conformance_step.dependOn(ensemble_package_step);
    conformance_step.dependOn(environment_package_step);
    // The signed benchmark package and the third party's own experience,
    // packaged by the published tool: both are read by name as well, and a
    // lane that cached neither had been passing on what an older run left.
    conformance_step.dependOn(&paper_verify.step);
    const third_party_pack = b.addRunArtifact(lens_validator_exe);
    third_party_pack.setCwd(b.path("."));
    third_party_pack.addArgs(&.{ "examples/third-party/aurora-nights", "--package", "zig-out/packages/aurora-nights" });
    conformance_step.dependOn(&third_party_pack.step);
    if (have_render_stack and gltf_module != null and target.result.os.tag == .macos) {
        const bgfx_lib = buildBgfxLib(b, target, optimize);
        const glfw_lib = buildGlfwLib(b, target, optimize);
        const shader_blobs_module = if (shaderc_exe) |tool| addShaderBlobs(b, tool, target, optimize) else null;

        // core/lens/runtime.zig's shader.pass proof needs the real
        // render.zig (loadLensProgram/currentShaderProfileTag), not
        // desktop.zig's own lower-level direct bgfx cImport - a second
        // module instance for the host target, sharing the same
        // shader_blobs the harness module below already builds.
        const makeup_mesh_module = b.createModule(.{ .root_source_file = b.path("core/tracking/makeup_mesh.zig"), .target = target, .optimize = optimize });
        const lash_mesh_module = b.createModule(.{ .root_source_file = b.path("core/tracking/lash_mesh.zig"), .target = target, .optimize = optimize });
        const render_module = b.createModule(.{
            .root_source_file = b.path("adapters/bgfx/render.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "math", .module = math_module },
                .{ .name = "makeup_mesh", .module = makeup_mesh_module },
                .{ .name = "face_mesh_topology", .module = face_mesh_topology_module },
                .{ .name = "face_geometry", .module = face_geometry_core_module },
                .{ .name = "lash_mesh", .module = lash_mesh_module },
            },
        });
        render_module.addIncludePath(b.path(".vendor/bgfx/include"));
        render_module.addIncludePath(b.path(".vendor/bx/include"));
        render_module.link_libc = true;
        addBgfxCallbacks(b, render_module);
        if (shader_blobs_module) |sb| render_module.addImport("shader_blobs", sb);
        if (host_asset) |am| render_module.addImport("image", am.image) else render_module.addImport("image", imageStubModule(b, target, optimize));
        attachC(b, render_module, "c", "adapters/bgfx/render_c.h");

        const harness_module = b.createModule(.{
            .root_source_file = b.path("harness/desktop.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "math", .module = math_module },
                .{ .name = "graph", .module = graph_module },
                .{ .name = "gltf", .module = gltf_module.? },
                .{ .name = "render", .module = render_module },
            },
        });
        harness_module.addIncludePath(b.path(".vendor/bgfx/include"));
        harness_module.addIncludePath(b.path(".vendor/bx/include"));
        harness_module.addIncludePath(b.path(".vendor/glfw/include"));
        harness_module.link_libc = true;
        if (shader_blobs_module) |sb| harness_module.addImport("shader_blobs", sb);
        harness_module.addIncludePath(b.path(".vendor/bimg/3rdparty/lodepng"));
        if (host_asset) |am| {
            // The real image adapter already compiles lodepng; importing it
            // here is the one provider, so the decoder is not double-linked.
            harness_module.addImport("image", am.image);
        } else {
            harness_module.addImport("image", imageStubModule(b, target, optimize));
            harness_module.addCSourceFile(.{
                .file = b.path("harness/lodepng_impl.c"),
                .flags = &.{ "-std=c99", "-fno-sanitize=undefined" },
            });
        }
        attachC(b, harness_module, "c", "harness/desktop_c.h");
        const harness_exe = b.addExecutable(.{
            .name = "harness",
            .root_module = harness_module,
        });
        harness_module.linkLibrary(bgfx_lib);
        harness_module.linkLibrary(glfw_lib);
        for ([_][]const u8{ "Metal", "QuartzCore", "Cocoa", "IOKit", "CoreFoundation", "Foundation", "AppKit", "CoreMedia", "CoreVideo", "VideoToolbox", "AVFoundation" }) |framework| {
            harness_exe.root_module.linkFramework(framework, .{});
        }
        b.installArtifact(harness_exe);
        const run_harness = b.addRunArtifact(harness_exe);
        run_harness.setCwd(b.path("."));
        run_harness.step.dependOn(lens_package_reference_step);
        addUserArgs(run_harness);
        harness_step.dependOn(&run_harness.step);

        // The conformance harness drives a reference lens through the
        // real ABI end to end (activation, render frame, screenshot),
        // not desktop.zig's own lower-level direct bgfx calls - it needs
        // its own abi module instance for that, real render.zig instead
        // of the stub every other abi_module instance on this target
        // uses, since this is the one host consumer that actually opens
        // a window and renders for real.
        const abi_conformance_module = b.createModule(.{
            .root_source_file = b.path("core/abi/abi.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "graph", .module = graph_module },
                .{ .name = "math", .module = math_module },
                .{ .name = "render", .module = render_module },
                .{ .name = "face", .module = face_module },
                .{ .name = "hand", .module = hand_core_module },
                .{ .name = "pose", .module = pose_core_module },
                .{ .name = "pet", .module = pet_core_module },
                .{ .name = "pet_face", .module = pet_face_core_module },
                .{ .name = "object", .module = object_core_module },
                .{ .name = "face_geometry", .module = face_geometry_core_module },
                .{ .name = "manifest", .module = lens_manifest_module },
                .{ .name = "trigger", .module = lens_trigger_module },
                .{ .name = "runtime", .module = lens_runtime_module },
            },
        });
        const conformance_png_module = pngModule(b, target, optimize);
        const conformance_barcode_module = barcodeModule(b, target, optimize);
        const conformance_medialib_module = medialibModule(b, target, optimize);
        const conformance_qr_module = qrModule(b, target, optimize);
        const conformance_jpeg_module = jpegModule(b, target, optimize);
        const conformance_color_module = colorModule(b, target, optimize);
        abi_conformance_module.addImport("png", conformance_png_module);
        abi_conformance_module.addImport("gif", gifModule(b, target, optimize));
        abi_conformance_module.addImport("jpeg", conformance_jpeg_module);
        abi_conformance_module.addImport("color", conformance_color_module);
        abi_conformance_module.addImport("media_recording", recordingModule(b, target, optimize, math_module, null));
        abi_conformance_module.addImport("media", mediaCoreModule(b, target, optimize, math_module));
        abi_conformance_module.addImport("perception", perceptionModule(b, target, optimize));
        abi_conformance_module.addImport("safety", safetyModule(b, target, optimize));
        abi_conformance_module.addImport("spatial", spatialModule(b, target, optimize, math_module));
        abi_conformance_module.addImport("fx_host", fxHostModule(b, target, optimize));
        abi_conformance_module.addImport("navmesh", navmeshModule(b, target, optimize));
        abi_conformance_module.addImport("text", textModule(b, target, optimize));
        abi_conformance_module.addImport("memory", memoryModule(b, target, optimize));
        abi_conformance_module.addImport("screen", screenModule(b, target, optimize));
        abi_conformance_module.addImport("screen_capture", screenCaptureModule(b, target, optimize));
        abi_conformance_module.addImport("media_video", mediaVideoModule(b, target, optimize, null));
        abi_conformance_module.addImport("photo", photoModule(b, target, optimize, null));
        const fft_abi_conformance_module = fftModule(b, target, optimize);
        abi_conformance_module.addImport("audio_analysis", audioAnalysisModule(b, target, optimize, fft_abi_conformance_module));
        abi_conformance_module.addImport("audio_mix", audioMixModule(b, target, optimize));
        abi_conformance_module.addImport("sfx", sfxModule(b, target, optimize));
        abi_conformance_module.addImport("music", musicModule(b, target, optimize));
        abi_conformance_module.addImport("barcode", conformance_barcode_module);
        abi_conformance_module.addImport("medialib", conformance_medialib_module);
        abi_conformance_module.addImport("archive", bundle_module);
        abi_conformance_module.addImport("edit", editModule(b, target, optimize, fft_abi_conformance_module));
        abi_conformance_module.addImport("qr", conformance_qr_module);
        abi_conformance_module.addImport("flash", flashModule(b, target, optimize));
        abi_conformance_module.addImport("formant", formantModule(b, target, optimize, fft_abi_conformance_module));
        abi_conformance_module.addImport("voice_convert", voiceConvertModule(b, target, optimize));
        abi_conformance_module.addImport("identity_face", identityFaceModule(b, target, optimize));
        abi_conformance_module.addImport("wardrobe_transfer", wardrobeTransferModule(b, target, optimize));
        abi_conformance_module.addImport("instance_matte", instanceMatteModule(b, target, optimize));
        abi_conformance_module.addImport("pitch", pitchModule(b, target, optimize));
        abi_conformance_module.addImport("separate", separateModule(b, target, optimize, fft_abi_conformance_module));
        abi_conformance_module.addImport("fingerprint", fingerprintModule(b, target, optimize, fft_abi_conformance_module));
        abi_conformance_module.addImport("layout", compositeLayoutModule(b, target, optimize));
        abi_conformance_module.addImport("geo", geoModule(b, target, optimize));
        abi_conformance_module.addImport("world_mesh", worldMeshModule(b, target, optimize));
        abi_conformance_module.addImport("font", fontModule(b, target, optimize));
        abi_conformance_module.addImport("stroke", strokeModule(b, target, optimize));
        abi_conformance_module.addImport("world_board", worldBoardModule(b, target, optimize));
        abi_conformance_module.addImport("physics", physicsModule(b, target, optimize, have_jolt));
        abi_conformance_module.addImport("script", scriptModule(b, target, optimize, have_quickjs));
        abi_conformance_module.addImport("gesture", gestureModule(b, target, optimize));
        abi_conformance_module.addImport("audio_playback", audioPlaybackModule(b, target, optimize, have_miniaudio));
        abi_conformance_module.addImport("particles", particlesModule(b, target, optimize));
        abi_conformance_module.addImport("sph", sphModule(b, target, optimize));
        abi_conformance_module.addImport("face106", face106_module);
        if (host_asset) |am| {
            abi_conformance_module.addImport("image", am.image);
            abi_conformance_module.addImport("asset", am.asset);
            if (gltf_module) |gm| abi_conformance_module.addImport("gltf", gm);
        }
        // Real tracking/segmentation/beauty for this consumer specifically
        // - a conformance proof against a stub capability only ever
        // exercises a lens's own degradation path (see the conformance-
        // harness history below), never the real thing a device runs.
        // Own module instances, the same reason runtime_ios/runtime_
        // android need their own: a fresh consumer needs a fresh linked
        // instance, not a shared one.
        const conformance_inference = have_inference_stack and flatc_exe != null;
        if (conformance_inference) {
            const runtime_conformance = b.createModule(.{
                .root_source_file = b.path("adapters/tracking/runtime.zig"),
                .target = target,
                .optimize = optimize,
            });
            runtime_conformance.link_libc = true;
            runtime_conformance.addImport("ml_delegate", b.createModule(.{ .root_source_file = b.path("core/tracking/ml_delegate.zig"), .target = target, .optimize = optimize }));
            runtime_conformance.addIncludePath(b.path(".vendor/litert"));
            attachC(b, runtime_conformance, "c", "adapters/tracking/runtime_c.h");
            const transpose_conv_bias_conformance = b.createModule(.{
                .root_source_file = b.path("adapters/tracking/transpose_conv_bias.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "runtime", .module = runtime_conformance },
                    .{ .name = "segment", .module = segment_module },
                },
            });
            transpose_conv_bias_conformance.link_libc = true;
            transpose_conv_bias_conformance.addIncludePath(b.path(".vendor/litert"));
            const tracking_conformance = b.createModule(.{
                .root_source_file = b.path("adapters/tracking/tracking.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "bundle", .module = bundle_module },
                    .{ .name = "runtime", .module = runtime_conformance },
                    .{ .name = "detector", .module = detector_module },
                    .{ .name = "sampler", .module = sampler_module },
                    .{ .name = "face", .module = face_module },
                    .{ .name = "hand", .module = hand_core_module },
                    .{ .name = "pose", .module = pose_core_module },
                    .{ .name = "pet", .module = pet_core_module },
                    .{ .name = "pet_face", .module = pet_face_core_module },
                    .{ .name = "object", .module = object_core_module },
                    .{ .name = "face_geometry", .module = face_geometry_core_module },
                    .{ .name = "tracker", .module = tracker_module },
                    .{ .name = "graph", .module = graph_module },
                    .{ .name = "math", .module = math_module },
                },
            });
            const segmentation_core_conformance = b.createModule(.{
                .root_source_file = b.path("adapters/tracking/segmentation_core.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "runtime", .module = runtime_conformance },
                    .{ .name = "sampler", .module = sampler_module },
                    .{ .name = "transpose_conv_bias", .module = transpose_conv_bias_conformance },
                },
            });
            const segmentation_conformance = b.createModule(.{
                .root_source_file = b.path("adapters/tracking/segmentation.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "sampler", .module = sampler_module },
                    .{ .name = "math", .module = math_module },
                    .{ .name = "segmentation_core", .module = segmentation_core_conformance },
                },
            });
            const ml_tensor_conformance = mlTensorModule(b, target, optimize);
            const ml_engine_conformance = mlEngineModule(b, target, optimize, runtime_conformance);
            const ml_sample_conformance = mlSampleModule(b, target, optimize, sampler_module, ml_engine_conformance);
            const diffusion_conformance = diffusionModule(b, target, optimize, ml_engine_conformance, ml_sample_conformance, sampler_module, math_module, ml_tensor_conformance, false);
            const ml_infer_core_conformance = b.createModule(.{
                .root_source_file = b.path("adapters/tracking/ml_infer_core.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "ml_engine", .module = ml_engine_conformance },
                    .{ .name = "ml_sample", .module = ml_sample_conformance },
                    .{ .name = "sampler", .module = sampler_module },
                    .{ .name = "ml_tensor", .module = ml_tensor_conformance },
                },
            });
            const ml_infer_conformance = b.createModule(.{
                .root_source_file = b.path("adapters/tracking/ml_infer.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "sampler", .module = sampler_module },
                    .{ .name = "math", .module = math_module },
                    .{ .name = "ml_tensor", .module = ml_tensor_conformance },
                    .{ .name = "ml_infer_core", .module = ml_infer_core_conformance },
                },
            });
            const beauty_conformance = b.createModule(.{
                .root_source_file = b.path("adapters/beauty/beauty.zig"),
                .target = target,
                .optimize = optimize,
                .imports = &.{
                    .{ .name = "face", .module = face_module },
                    .{ .name = "face106", .module = face106_module },
                },
            });
            abi_conformance_module.addImport("tracking", tracking_conformance);
            abi_conformance_module.addImport("segmentation", segmentation_conformance);
            abi_conformance_module.addImport("ml_infer", ml_infer_conformance);
            abi_conformance_module.addImport("text_infer", textInferModule(b, target, optimize, ml_infer_conformance));
            abi_conformance_module.addImport("diffusion", diffusion_conformance);
            abi_conformance_module.addImport("beauty", beauty_conformance);
        } else {
            abi_conformance_module.addImport("tracking", trackingStubModule(b, target, optimize, face_module, hand_core_module, pose_core_module, pet_core_module, pet_face_core_module, object_core_module, math_module));
            abi_conformance_module.addImport("segmentation", segmentationStubModule(b, target, optimize, math_module));
            const stub_ml_tensor_conf = mlTensorModule(b, target, optimize);
            {
                const conf_stub_ml_infer = mlInferOnnxModule(b, target, optimize, math_module, stub_ml_tensor_conf, sampler_module);
                abi_conformance_module.addImport("ml_infer", conf_stub_ml_infer);
                abi_conformance_module.addImport("text_infer", textInferModule(b, target, optimize, conf_stub_ml_infer));
            }
            abi_conformance_module.addImport("diffusion", diffusionOnnxModule(b, target, optimize, math_module, stub_ml_tensor_conf, sampler_module));
            abi_conformance_module.addImport("beauty", beautyStubModule(b, target, optimize, face_module));
        }
        const conformance_module = b.createModule(.{
            .root_source_file = b.path("harness/conformance.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "abi", .module = abi_conformance_module },
                .{ .name = "sampler", .module = sampler_module },
                .{ .name = "math", .module = math_module },
            },
        });
        conformance_module.addImport("wav", wavModule(b, target, optimize));
        // The container reader, so a proof reads a written file with the
        // engine's own reader rather than a decoder's summary of it.
        conformance_module.addImport("media", mediaCoreModule(b, target, optimize, math_module));
        if (host_asset) |am| conformance_module.addImport("image", am.image);
        conformance_module.addImport("png", conformance_png_module);
        conformance_module.addImport("gif", gifModule(b, target, optimize));
        conformance_module.addImport("jpeg", conformance_jpeg_module);
        conformance_module.addImport("color", conformance_color_module);
        conformance_module.addImport("barcode", conformance_barcode_module);
        conformance_module.addImport("medialib", conformance_medialib_module);
        conformance_module.addImport("qr", conformance_qr_module);
        // The hostile-input tripwire drives the untrusted parsers directly.
        conformance_module.addImport("manifest", lens_manifest_module);
        conformance_module.addImport("material", material_module);
        // The same module instance the render backend imports: one file, one
        // module, so the strip geometry the proof checks is the one drawn.
        conformance_module.addImport("lash_mesh", lash_mesh_module);
        conformance_module.addImport("face_geometry", face_geometry_core_module);
        // The face mesh topology the swap proof reads: the same feather and
        // landmark projection the renderer draws with.
        conformance_module.addImport("face_mesh_topology", face_mesh_topology_module);
        if (gltf_module) |gm| conformance_module.addImport("gltf", gm);
        const world_replay_module = b.createModule(.{
            .root_source_file = b.path("harness/world_replay.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "math", .module = math_module }},
        });
        conformance_module.addImport("world_replay", world_replay_module);
        test_step.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = world_replay_module })).step);
        conformance_module.addIncludePath(b.path(".vendor/glfw/include"));
        // Declarations only - the gpupixel archive already carries a
        // compiled stb_image implementation on this macOS-only target,
        // the same reason tracking_module's own include here needs no
        // paired stb_image_impl.c source file.
        conformance_module.addIncludePath(b.path(".vendor/gpupixel/third_party/stb/include/stb"));
        conformance_module.link_libc = true;
        attachC(b, conformance_module, "c", "harness/conformance_c.h");
        attachC(b, conformance_module, "stb", "harness/stb_c.h");
        const conformance_exe = b.addExecutable(.{
            .name = "conformance",
            .root_module = conformance_module,
        });
        conformance_module.linkLibrary(bgfx_lib);
        conformance_module.linkLibrary(glfw_lib);
        if (conformance_inference) {
            conformance_module.link_libcpp = true;
            conformance_module.linkLibrary(buildTfliteLib(b, target, optimize, flatc_exe.?, null, null));
            conformance_module.linkLibrary(buildXnnpackLib(b, target, optimize, null, null));
            conformance_module.linkLibrary(buildAbseilLib(b, target, optimize, null));
            conformance_module.linkLibrary(buildRuyLib(b, target, optimize, null));
            conformance_module.linkLibrary(buildFarmhashLib(b, target, optimize, null));
            conformance_module.linkLibrary(buildFlatbuffersLib(b, target, optimize, null));
            conformance_module.linkLibrary(buildFft2dLib(b, target, optimize, null));
            conformance_module.linkLibrary(buildCpuinfoLib(b, target, optimize, null));
            conformance_module.linkLibrary(buildPthreadpoolLib(b, target, optimize, null));
            // beauty.zig's real implementation calls into the GPUPixel-
            // backed shim (adapters/beauty/beauty_shim_apple.mm) - this
            // target is already macOS-only (harness_step's own outer
            // condition), the same reason tracking_module links it
            // unconditionally too.
            conformance_module.linkLibrary(buildGpupixelLib(b, target, optimize, null));
            conformance_module.linkFramework("AppKit", .{});
            conformance_module.linkFramework("OpenGL", .{});
            conformance_module.linkFramework("CoreVideo", .{});
        }
        for ([_][]const u8{ "Metal", "QuartzCore", "Cocoa", "IOKit", "CoreFoundation", "Foundation", "AppKit", "CoreMedia", "CoreVideo", "VideoToolbox", "AVFoundation" }) |framework| {
            conformance_exe.root_module.linkFramework(framework, .{});
        }
        b.installArtifact(conformance_exe);
        const run_conformance = b.addRunArtifact(conformance_exe);
        run_conformance.setCwd(b.path("."));
        run_conformance.step.dependOn(lens_package_reference_step);
        addUserArgs(run_conformance);
        conformance_step.dependOn(&run_conformance.step);

        // bgfx is one per process, so bringing renderers up and down cannot be
        // proven inside a run that already holds one. Its own run, on the same
        // step, so the merge bar covers it: nothing held this until a phone died
        // on the fifteenth engine of a test suite.
        const run_lifecycle = b.addRunArtifact(conformance_exe);
        run_lifecycle.setCwd(b.path("."));
        run_lifecycle.addArg("--lifecycle");
        conformance_step.dependOn(&run_lifecycle.step);

        // The leak gates ride the merge bar where the render stack exists:
        // on macOS `zig build ci` runs the full conformance, submit and
        // render and capture and record and loaders included. Non-GPU
        // hosts still run the headless lifecycle proof through test_step.
        ci_step.dependOn(conformance_step);
    } else {
        const missing = b.addFail("gosslens: harness needs macos and synced render vendors, run zig build vendor-sync");
        harness_step.dependOn(&missing.step);
        conformance_step.dependOn(&missing.step);
    }
}

// bx, bimg, and bgfx compile as one static library from their amalgamated
// sources; zig is the C++ and Objective-C++ compiler for every target,
// device targets included. Debug config follows the zig optimize mode.
fn ndkSysroot(b: *std.Build) ?[]const u8 {
    const host = @import("builtin").os.tag;
    const prebuilt = switch (host) {
        .macos => "darwin-x86_64",
        .windows => "windows-x86_64",
        else => "linux-x86_64",
    };
    // CI runners and other machines name the NDK through the standard
    // environment variables; a default sdk install is the fallback, under
    // the per-host location the sdk manager writes.
    for ([_][]const u8{ "ANDROID_NDK_ROOT", "ANDROID_NDK_HOME", "ANDROID_NDK_LATEST_HOME" }) |name| {
        if (b.graph.environ_map.get(name)) |root| {
            const sysroot = b.pathJoin(&.{ root, "toolchains", "llvm", "prebuilt", prebuilt, "sysroot" });
            rootDir(b).handle.access(b.graph.io, sysroot, .{}) catch continue;
            return sysroot;
        }
    }
    const sdk = if (host == .windows)
        b.pathJoin(&.{ b.graph.environ_map.get("LOCALAPPDATA") orelse return null, "Android", "Sdk" })
    else
        b.pathJoin(&.{ b.graph.environ_map.get("HOME") orelse return null, "Library", "Android", "sdk" });
    const sysroot = b.pathJoin(&.{ sdk, "ndk", ndk_version, "toolchains", "llvm", "prebuilt", prebuilt, "sysroot" });
    rootDir(b).handle.access(b.graph.io, sysroot, .{}) catch return null;
    return sysroot;
}

/// The libc paths file an android target compiles against. Every field has to be present or
/// the parse fails, and a linux target also has to name a cc_dir holding crtbegin: the NDK
/// keeps those beside crt1.o, so the two directories are the one directory here.
fn androidLibcFile(b: *std.Build, name: []const u8, sysroot: []const u8, triple: []const u8) std.Build.LazyPath {
    const crt = b.fmt("{s}/usr/lib/{s}/{d}", .{ sysroot, triple, android_api_level });
    return b.addWriteFiles().add(name, b.fmt(
        \\include_dir={s}/usr/include
        \\sys_include_dir={s}/usr/include/{s}
        \\crt_dir={s}
        \\cc_dir={s}
        \\msvc_lib_dir=
        \\kernel32_lib_dir=
        \\darwin_sdk_dir=
        \\
    , .{ sysroot, sysroot, triple, crt, crt }));
}

/// The NDK toolchain triple naming an arch's per-arch include and lib
/// directories under the sysroot.
fn androidTriple(arch: std.Target.Cpu.Arch) []const u8 {
    return switch (arch) {
        .aarch64 => "aarch64-linux-android",
        .x86_64 => "x86_64-linux-android",
        .x86 => "i686-linux-android",
        .arm => "arm-linux-androideabi",
        else => "aarch64-linux-android",
    };
}

fn addNdkPaths(b: *std.Build, module: *std.Build.Module, sysroot: []const u8, triple: []const u8) void {
    module.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ sysroot, "usr", "include" }) });
    module.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ sysroot, "usr", "include", triple }) });
    module.addLibraryPath(.{ .cwd_relative = b.pathJoin(&.{ sysroot, "usr", "lib", triple, b.fmt("{d}", .{android_api_level}) }) });
    // Bionic's cdefs.h refuses to compile at all unless the api level
    // reached it through the target triple. translate-c does not carry the
    // level into the triple it hands clang, so every module that cImports a
    // bionic header states the level here instead.
    module.addCMacro("__ANDROID_MIN_SDK_VERSION__", b.fmt("{d}", .{android_api_level}));
}

/// Hands a module the C it used to @cImport, as an import named `name`: a translate-c step over
/// `header` that sees every include path and macro the module itself sees. Called once the
/// module's paths and macros are all on it, since it reads them at this moment.
fn attachC(b: *std.Build, module: *std.Build.Module, name: []const u8, header: []const u8) void {
    // Translation needs the C library's own headers wherever the module does not say
    // otherwise; an Android module states its sysroot instead, since Zig's bundled bionic
    // headers would clash with the NDK's.
    const target = module.resolved_target.?;
    const tc = b.addTranslateC(.{
        .root_source_file = b.path(header),
        .target = target,
        .optimize = module.optimize.?,
        .link_libc = module.link_libc orelse !target.result.abi.isAndroid(),
    });
    for (module.include_dirs.items) |dir| switch (dir) {
        .path => |path| tc.addIncludePath(path),
        .path_system => |path| tc.addSystemIncludePath(path),
        .path_after => |path| tc.addAfterIncludePath(path),
        else => {},
    };
    for (module.c_macros.items) |macro| tc.defineCMacroRaw(macro[2..]);
    module.addImport(name, tc.createModule());
}

/// Gives a module that compiles vendored C its target's sysroot include
/// paths - android's NDK, ios's Apple SDK, or emscripten's vendored sysroot -
/// so quickjs and miniaudio build on device and web like the render adapter's
/// own C already does. A no-op on host, which finds libc via the toolchain.
fn addCTargetSysroot(b: *std.Build, module: *std.Build.Module, target: std.Build.ResolvedTarget) void {
    if (target.result.abi.isAndroid()) {
        module.pic = true;
        if (ndkSysroot(b)) |sysroot| addNdkPaths(b, module, sysroot, androidTriple(target.result.cpu.arch));
    } else if (target.result.os.tag == .ios) {
        addAppleSdkPaths(b, module);
    } else if (target.result.os.tag == .emscripten) {
        module.addSystemIncludePath(b.path(".vendor/emscripten/emscripten/cache/sysroot/include"));
    }
}

const AndroidAbi = struct { cpu: std.Target.Cpu.Arch, dir: []const u8 };

fn addAndroidStep(b: *std.Build, optimize: std.builtin.OptimizeMode, shaderc_exe: ?*std.Build.Step.Compile, flatc_exe: ?*std.Build.Step.Compile) void {
    const android_step = b.step("android", "Build libgosslens.so for android arm64-v8a and x86_64");
    const shaderc_tool = shaderc_exe orelse {
        android_step.dependOn(&b.addFail("gosslens: shader compiler unavailable, run zig build vendor-sync").step);
        return;
    };
    const sysroot = ndkSysroot(b) orelse {
        const missing = b.addFail(b.fmt("gosslens: ndk {s} not found; install it or point ANDROID_NDK_ROOT at it", .{ndk_version}));
        android_step.dependOn(&missing.step);
        return;
    };
    // arm64-v8a covers every current device and an arm64 emulator; x86_64
    // covers an Intel-host emulator. Each abi installs its own libgosslens.so
    // under its jniLibs directory.
    // One slice at a time: linking a slice holds the whole vendored tree at
    // once, and two of those together is more memory than a 16 GB runner has.
    // The device probe for the offline export: the composite's own cpu pixels
    // through the platform encoder, then the file read back to measure how far
    // the two tracks ended up apart.
    {
        const triple = androidTriple(.aarch64);
        const probe_target = b.resolveTargetQuery(.{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .android, .android_api_level = 29 });
        // A probe is built safe rather than fast: it measures a device, and a
        // measurement that trips an overflow silently measures nothing.
        const probe_optimize: std.builtin.OptimizeMode = .ReleaseSafe;
        const math_probe = b.createModule(.{ .root_source_file = b.path("core/math/math.zig"), .target = probe_target, .optimize = probe_optimize });
        const image_probe = realAssetModules(b, probe_target, probe_optimize, null).image;
        const probe_module = b.createModule(.{
            .root_source_file = b.path("harness/export_sync.zig"),
            .target = probe_target,
            .optimize = probe_optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "media_recording", .module = recordingModule(b, probe_target, probe_optimize, math_probe, image_probe) },
                .{ .name = "media", .module = mediaCoreModule(b, probe_target, probe_optimize, math_probe) },
            },
        });
        addNdkPaths(b, probe_module, sysroot, triple);
        for ([_][]const u8{ "mediandk", "android", "log" }) |lib| probe_module.linkSystemLibrary(lib, .{});
        const probe_exe = b.addExecutable(.{ .name = "gosslens-export-sync", .root_module = probe_module });
        probe_exe.setLibCFile(androidLibcFile(b, "android-libc-export-sync.txt", sysroot, triple));
        const probe_install = b.addInstallArtifact(probe_exe, .{ .dest_dir = .{ .override = .{ .custom = "android/probe" } } });
        b.step("android-export-sync", "Build the device probe that exports from cpu frames and measures track sync").dependOn(&probe_install.step);

        // The playback side of the same question: the scheduler against real
        // decoders, with a reel of more media than the budget holds.
        const decode_module = b.createModule(.{
            .root_source_file = b.path("harness/reel_decode.zig"),
            .target = probe_target,
            .optimize = probe_optimize,
            .link_libc = true,
            .imports = &.{
                .{ .name = "media_recording", .module = recordingModule(b, probe_target, probe_optimize, math_probe, image_probe) },
                .{ .name = "media_video", .module = mediaVideoModule(b, probe_target, probe_optimize, image_probe) },
                .{ .name = "edit", .module = editModule(b, probe_target, probe_optimize, fftModule(b, probe_target, probe_optimize)) },
                .{ .name = "media", .module = mediaCoreModule(b, probe_target, probe_optimize, math_probe) },
            },
        });
        addNdkPaths(b, decode_module, sysroot, triple);
        for ([_][]const u8{ "mediandk", "android", "log" }) |lib| decode_module.linkSystemLibrary(lib, .{});
        const decode_exe = b.addExecutable(.{ .name = "gosslens-reel-decode", .root_module = decode_module });
        decode_exe.setLibCFile(androidLibcFile(b, "android-libc-reel-decode.txt", sysroot, triple));
        const decode_install = b.addInstallArtifact(decode_exe, .{ .dest_dir = .{ .override = .{ .custom = "android/probe" } } });
        b.step("android-reel-decode", "Build the device probe that drives the scheduler against real decoders").dependOn(&decode_install.step);

        // The benchmark slice on a device, through the library a host links
        // rather than through the engine's own sources.
        const slice_module = b.createModule(.{
            .root_source_file = b.path("harness/slice_device.zig"),
            .target = probe_target,
            .optimize = probe_optimize,
            .link_libc = true,
        });
        addNdkPaths(b, slice_module, sysroot, triple);
        for ([_][]const u8{ "log", "dl" }) |lib| slice_module.linkSystemLibrary(lib, .{});
        const slice_exe = b.addExecutable(.{ .name = "gosslens-slice-device", .root_module = slice_module });
        slice_exe.setLibCFile(androidLibcFile(b, "android-libc-slice-device.txt", sysroot, triple));
        const slice_install = b.addInstallArtifact(slice_exe, .{ .dest_dir = .{ .override = .{ .custom = "android/probe" } } });
        b.step("android-slice", "Build the device probe that runs the benchmark slice through the shipped library").dependOn(&slice_install.step);

        // The whole pipeline on a device: tracking, segmentation, the draw and
        // the handoff, measured frame by frame at camera cadence.
        const pipeline_module = b.createModule(.{
            .root_source_file = b.path("harness/pipeline_device.zig"),
            .target = probe_target,
            .optimize = probe_optimize,
            .link_libc = true,
        });
        addNdkPaths(b, pipeline_module, sysroot, triple);
        for ([_][]const u8{ "log", "dl" }) |lib| pipeline_module.linkSystemLibrary(lib, .{});
        const pipeline_exe = b.addExecutable(.{ .name = "gosslens-pipeline-device", .root_module = pipeline_module });
        pipeline_exe.setLibCFile(androidLibcFile(b, "android-libc-pipeline-device.txt", sysroot, triple));
        const pipeline_install = b.addInstallArtifact(pipeline_exe, .{ .dest_dir = .{ .override = .{ .custom = "android/probe" } } });
        b.step("android-pipeline", "Build the device probe that measures the whole pipeline frame by frame").dependOn(&pipeline_install.step);

        // The drawing passes on a device, through a window a reader consumes
        // rather than a screen the process does not have.
        const render_module = b.createModule(.{
            .root_source_file = b.path("harness/render_device.zig"),
            .target = probe_target,
            .optimize = probe_optimize,
            .link_libc = true,
        });
        addNdkPaths(b, render_module, sysroot, triple);
        for ([_][]const u8{ "log", "dl" }) |lib| render_module.linkSystemLibrary(lib, .{});
        const render_exe = b.addExecutable(.{ .name = "gosslens-render-device", .root_module = render_module });
        render_exe.setLibCFile(androidLibcFile(b, "android-libc-render-device.txt", sysroot, triple));
        const render_install = b.addInstallArtifact(render_exe, .{ .dest_dir = .{ .override = .{ .custom = "android/probe" } } });
        b.step("android-render", "Build the device probe that draws a join and every benchmark family on a device").dependOn(&render_install.step);
    }

    var earlier: ?*std.Build.Step = null;
    for ([_]AndroidAbi{
        .{ .cpu = .aarch64, .dir = "arm64-v8a" },
        .{ .cpu = .x86_64, .dir = "x86_64" },
    }) |abi_target| {
        const so = addAndroidSlice(b, abi_target, sysroot, optimize, shaderc_tool, flatc_exe);
        stripShipped(so.root_module, optimize);
        if (earlier) |prior| so.step.dependOn(prior);
        const install = b.addInstallArtifact(so, .{ .dest_dir = .{ .override = .{ .custom = b.fmt("android/{s}", .{abi_target.dir}) } } });
        earlier = &install.step;
        android_step.dependOn(&install.step);
    }
}

fn addAndroidSlice(b: *std.Build, abi_target: AndroidAbi, sysroot: []const u8, optimize: std.builtin.OptimizeMode, shaderc_tool: *std.Build.Step.Compile, flatc_exe: ?*std.Build.Step.Compile) *std.Build.Step.Compile {
    const abi_triple = androidTriple(abi_target.cpu);
    var android_query: std.Target.Query = .{
        .cpu_arch = abi_target.cpu,
        .os_tag = .linux,
        .abi = .android,
        .android_api_level = 29,
    };
    // The Android x86_64 ABI guarantees SSE4.2 + POPCNT (the x86-64-v2 level);
    // bx's x86 SIMD path needs SSE4.1, which the bare baseline x86_64 model
    // lacks. Pin v2 so the vendored C SIMD compiles against the real device
    // baseline rather than SSE2-only.
    if (abi_target.cpu == .x86_64) android_query.cpu_model = .{ .explicit = &std.Target.x86.cpu.x86_64_v2 };
    const android_target = b.resolveTargetQuery(android_query);

    const math_android = b.createModule(.{ .root_source_file = b.path("core/math/math.zig"), .target = android_target, .optimize = optimize });
    const graph_android = b.createModule(.{ .root_source_file = b.path("core/graph/graph.zig"), .target = android_target, .optimize = optimize });
    const makeup_mesh_android = b.createModule(.{ .root_source_file = b.path("core/tracking/makeup_mesh.zig"), .target = android_target, .optimize = optimize });
    const face_mesh_topology_android = b.createModule(.{ .root_source_file = b.path("core/tracking/face_mesh_topology.zig"), .target = android_target, .optimize = optimize });
    const tracking_cores_android = trackingCoreModules(b, android_target, optimize, math_android);
    const lash_mesh_android = b.createModule(.{ .root_source_file = b.path("core/tracking/lash_mesh.zig"), .target = android_target, .optimize = optimize });
    const render_android = b.createModule(.{
        .root_source_file = b.path("adapters/bgfx/render.zig"),
        .target = android_target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "math", .module = math_android },
            .{ .name = "makeup_mesh", .module = makeup_mesh_android },
            .{ .name = "face_mesh_topology", .module = face_mesh_topology_android },
            .{ .name = "face_geometry", .module = tracking_cores_android.face_geometry },
            .{ .name = "lash_mesh", .module = lash_mesh_android },
        },
    });
    render_android.addIncludePath(b.path(".vendor/bgfx/include"));
    render_android.addIncludePath(b.path(".vendor/bx/include"));
    render_android.link_libc = true;
    addNdkPaths(b, render_android, sysroot, abi_triple);
    // Bionic annotates array parameters with nullability keywords that
    // translate-c rejects; neutralizing them costs only the annotations.
    render_android.addCMacro("_Nonnull", "");
    render_android.addCMacro("_Nullable", "");
    addBgfxCallbacks(b, render_android);
    attachC(b, render_android, "c", "adapters/bgfx/render_c.h");
    attachC(b, render_android, "vk_c", "adapters/bgfx/android_vk_c.h");
    attachC(b, render_android, "vk_probe_c", "adapters/bgfx/vulkan_probe_c.h");
    render_android.addImport("shader_blobs", addShaderBlobs(b, shaderc_tool, android_target, optimize));
    const abi_android = b.createModule(.{
        .root_source_file = b.path("core/abi/abi.zig"),
        .target = android_target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "graph", .module = graph_android },
            .{ .name = "math", .module = math_android },
            .{ .name = "render", .module = render_android },
        },
    });
    const libc_txt = androidLibcFile(b, b.fmt("android-libc-{s}.txt", .{abi_target.dir}), sysroot, abi_triple);

    abi_android.addImport("face", tracking_cores_android.face);
    abi_android.addImport("hand", tracking_cores_android.hand);
    abi_android.addImport("pose", tracking_cores_android.pose);
    abi_android.addImport("pet", tracking_cores_android.pet);
    abi_android.addImport("pet_face", tracking_cores_android.pet_face);
    abi_android.addImport("object", tracking_cores_android.object);
    abi_android.addImport("face_geometry", tracking_cores_android.face_geometry);
    abi_android.addImport("png", pngModule(b, android_target, optimize));
    abi_android.addImport("gif", gifModule(b, android_target, optimize));
    abi_android.addImport("jpeg", jpegModule(b, android_target, optimize));
    abi_android.addImport("color", colorModule(b, android_target, optimize));

    abi_android.addImport("media", mediaCoreModule(b, android_target, optimize, math_android));
    abi_android.addImport("perception", perceptionModule(b, android_target, optimize));
    abi_android.addImport("safety", safetyModule(b, android_target, optimize));
    abi_android.addImport("spatial", spatialModule(b, android_target, optimize, math_android));
    abi_android.addImport("fx_host", fxHostModule(b, android_target, optimize));
    abi_android.addImport("navmesh", navmeshModule(b, android_target, optimize));
    const fft_abi_android = fftModule(b, android_target, optimize);
    abi_android.addImport("audio_analysis", audioAnalysisModule(b, android_target, optimize, fft_abi_android));
    abi_android.addImport("audio_mix", audioMixModule(b, android_target, optimize));
    abi_android.addImport("sfx", sfxModule(b, android_target, optimize));
    abi_android.addImport("music", musicModule(b, android_target, optimize));
    abi_android.addImport("barcode", barcodeModule(b, android_target, optimize));
    abi_android.addImport("medialib", medialibModule(b, android_target, optimize));
    abi_android.addImport("archive", tracking_cores_android.bundle);
    abi_android.addImport("edit", editModule(b, android_target, optimize, fft_abi_android));
    abi_android.addImport("text", textModule(b, android_target, optimize));
    abi_android.addImport("memory", memoryModule(b, android_target, optimize));
    abi_android.addImport("screen", screenModule(b, android_target, optimize));
    abi_android.addImport("screen_capture", screenCaptureModule(b, android_target, optimize));
    abi_android.addImport("qr", qrModule(b, android_target, optimize));
    abi_android.addImport("flash", flashModule(b, android_target, optimize));
    abi_android.addImport("formant", formantModule(b, android_target, optimize, fft_abi_android));
    abi_android.addImport("voice_convert", voiceConvertModule(b, android_target, optimize));
    abi_android.addImport("identity_face", identityFaceModule(b, android_target, optimize));
    abi_android.addImport("wardrobe_transfer", wardrobeTransferModule(b, android_target, optimize));
    abi_android.addImport("instance_matte", instanceMatteModule(b, android_target, optimize));
    abi_android.addImport("pitch", pitchModule(b, android_target, optimize));
    abi_android.addImport("separate", separateModule(b, android_target, optimize, fft_abi_android));
    abi_android.addImport("fingerprint", fingerprintModule(b, android_target, optimize, fft_abi_android));
    abi_android.addImport("layout", compositeLayoutModule(b, android_target, optimize));
    abi_android.addImport("geo", geoModule(b, android_target, optimize));
    abi_android.addImport("world_mesh", worldMeshModule(b, android_target, optimize));
    abi_android.addImport("font", fontModule(b, android_target, optimize));
    abi_android.addImport("stroke", strokeModule(b, android_target, optimize));
    abi_android.addImport("world_board", worldBoardModule(b, android_target, optimize));
    abi_android.addImport("physics", physicsModule(b, android_target, optimize, true));
    abi_android.addImport("script", scriptModule(b, android_target, optimize, true));
    abi_android.addImport("gesture", gestureModule(b, android_target, optimize));
    abi_android.addImport("audio_playback", audioPlaybackModule(b, android_target, optimize, true));
    abi_android.addImport("particles", particlesModule(b, android_target, optimize));
    abi_android.addImport("sph", sphModule(b, android_target, optimize));
    const lens_manifest_android = b.createModule(.{
        .root_source_file = b.path("core/lens/manifest.zig"),
        .target = android_target,
        .optimize = optimize,
    });
    lens_manifest_android.addImport("material", materialModule(b, android_target, optimize));
    const lens_trigger_android = b.createModule(.{
        .root_source_file = b.path("core/lens/trigger.zig"),
        .target = android_target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "face", .module = tracking_cores_android.face }, .{ .name = "hand", .module = tracking_cores_android.hand }, .{ .name = "pose", .module = tracking_cores_android.pose }, .{ .name = "pet", .module = tracking_cores_android.pet }, .{ .name = "object", .module = tracking_cores_android.object } },
    });
    const lens_animation_android = b.createModule(.{
        .root_source_file = b.path("core/lens/animation.zig"),
        .target = android_target,
        .optimize = optimize,
    });
    const lens_runtime_android = b.createModule(.{
        .root_source_file = b.path("core/lens/runtime.zig"),
        .target = android_target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "graph", .module = graph_android },
            .{ .name = "manifest", .module = lens_manifest_android },
            .{ .name = "trigger", .module = lens_trigger_android },
            .{ .name = "animation", .module = lens_animation_android },
            .{ .name = "face", .module = tracking_cores_android.face },
        },
    });
    abi_android.addImport("manifest", lens_manifest_android);
    abi_android.addImport("trigger", lens_trigger_android);
    lens_runtime_android.addImport("logic", logicModule(b, android_target, optimize, lens_trigger_android));
    abi_android.addImport("runtime", lens_runtime_android);
    const have_inference_stack = vendorHas(b, &.{ ".vendor/litert/tflite/CMakeLists.txt", ".vendor/xnnpack/CMakeLists.txt", ".vendor/fft2d/fftsg2d.c" });
    const flatc_android = flatc_exe;
    const inference_android = have_inference_stack and flatc_android != null;
    if (inference_android) {
        const runtime_android = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/runtime.zig"),
            .target = android_target,
            .optimize = optimize,
        });
        runtime_android.link_libc = true;
        runtime_android.addImport("ml_delegate", b.createModule(.{ .root_source_file = b.path("core/tracking/ml_delegate.zig"), .target = android_target, .optimize = optimize }));
        runtime_android.addIncludePath(b.path(".vendor/litert"));
        addNdkPaths(b, runtime_android, sysroot, abi_triple);
        runtime_android.addCMacro("_Nonnull", "");
        runtime_android.addCMacro("_Nullable", "");
        attachC(b, runtime_android, "c", "adapters/tracking/runtime_c.h");
        const tracking_android = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/tracking.zig"),
            .target = android_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "bundle", .module = tracking_cores_android.bundle },
                .{ .name = "runtime", .module = runtime_android },
                .{ .name = "detector", .module = tracking_cores_android.detector },
                .{ .name = "sampler", .module = tracking_cores_android.sampler },
                .{ .name = "face", .module = tracking_cores_android.face },
                .{ .name = "hand", .module = tracking_cores_android.hand },
                .{ .name = "pose", .module = tracking_cores_android.pose },
                .{ .name = "pet", .module = tracking_cores_android.pet },
                .{ .name = "pet_face", .module = tracking_cores_android.pet_face },
                .{ .name = "object", .module = tracking_cores_android.object },
                .{ .name = "tracker", .module = tracking_cores_android.tracker },
                .{ .name = "graph", .module = graph_android },
                .{ .name = "math", .module = math_android },
            },
        });
        abi_android.addImport("tracking", tracking_android);
        const segment_android = b.createModule(.{
            .root_source_file = b.path("core/tracking/segment.zig"),
            .target = android_target,
            .optimize = optimize,
        });
        const transpose_conv_bias_android = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/transpose_conv_bias.zig"),
            .target = android_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "runtime", .module = runtime_android },
                .{ .name = "segment", .module = segment_android },
            },
        });
        transpose_conv_bias_android.link_libc = true;
        transpose_conv_bias_android.addIncludePath(b.path(".vendor/litert"));
        const segmentation_core_android = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/segmentation_core.zig"),
            .target = android_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "runtime", .module = runtime_android },
                .{ .name = "sampler", .module = tracking_cores_android.sampler },
                .{ .name = "transpose_conv_bias", .module = transpose_conv_bias_android },
            },
        });
        const segmentation_android = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/segmentation.zig"),
            .target = android_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "sampler", .module = tracking_cores_android.sampler },
                .{ .name = "math", .module = math_android },
                .{ .name = "segmentation_core", .module = segmentation_core_android },
            },
        });
        abi_android.addImport("segmentation", segmentation_android);
        const ml_tensor_android = mlTensorModule(b, android_target, optimize);
        const ml_engine_android = mlEngineModule(b, android_target, optimize, runtime_android);
        const ml_sample_android = mlSampleModule(b, android_target, optimize, tracking_cores_android.sampler, ml_engine_android);
        const diffusion_android = diffusionModule(b, android_target, optimize, ml_engine_android, ml_sample_android, tracking_cores_android.sampler, math_android, ml_tensor_android, false);
        const ml_infer_core_android = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/ml_infer_core.zig"),
            .target = android_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "ml_engine", .module = ml_engine_android },
                .{ .name = "ml_sample", .module = ml_sample_android },
                .{ .name = "sampler", .module = tracking_cores_android.sampler },
                .{ .name = "ml_tensor", .module = ml_tensor_android },
            },
        });
        const ml_infer_android = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/ml_infer.zig"),
            .target = android_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "sampler", .module = tracking_cores_android.sampler },
                .{ .name = "math", .module = math_android },
                .{ .name = "ml_tensor", .module = ml_tensor_android },
                .{ .name = "ml_infer_core", .module = ml_infer_core_android },
            },
        });
        abi_android.addImport("ml_infer", ml_infer_android);
        abi_android.addImport("text_infer", textInferModule(b, android_target, optimize, ml_infer_android));
        abi_android.addImport("diffusion", diffusion_android);
        const face106_android = b.createModule(.{
            .root_source_file = b.path("core/tracking/face106.zig"),
            .target = android_target,
            .optimize = optimize,
            .imports = &.{.{ .name = "face", .module = tracking_cores_android.face }},
        });
        abi_android.addImport("face106", face106_android);
        const beauty_android_module = b.createModule(.{
            .root_source_file = b.path("adapters/beauty/beauty.zig"),
            .target = android_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "face", .module = tracking_cores_android.face },
                .{ .name = "face106", .module = face106_android },
            },
        });
        abi_android.addImport("beauty", beauty_android_module);
    } else {
        abi_android.addImport("tracking", trackingStubModule(b, android_target, optimize, tracking_cores_android.face, tracking_cores_android.hand, tracking_cores_android.pose, tracking_cores_android.pet, tracking_cores_android.pet_face, tracking_cores_android.object, math_android));
        abi_android.addImport("segmentation", segmentationStubModule(b, android_target, optimize, math_android));
        const stub_ml_tensor_android = mlTensorModule(b, android_target, optimize);
        {
            const android_stub_ml_infer = mlInferOnnxModule(b, android_target, optimize, math_android, stub_ml_tensor_android, tracking_cores_android.sampler);
            abi_android.addImport("ml_infer", android_stub_ml_infer);
            abi_android.addImport("text_infer", textInferModule(b, android_target, optimize, android_stub_ml_infer));
        }
        abi_android.addImport("diffusion", diffusionOnnxModule(b, android_target, optimize, math_android, stub_ml_tensor_android, tracking_cores_android.sampler));
        abi_android.addImport("beauty", beautyStubModule(b, android_target, optimize, tracking_cores_android.face));
    }
    const have_cgltf_android = vendorHas(b, &.{".vendor/cgltf/cgltf.h"});
    const gltf_android = if (have_cgltf_android) gltfModule(b, android_target, optimize, math_android) else null;
    const android_asset = realAssetModules(b, android_target, optimize, gltf_android);
    abi_android.addImport("image", android_asset.image);
    // Now that the android image adapter exists, wire the video decoder and
    // the HEIC photo encoder that convert through it.
    abi_android.addImport("media_video", mediaVideoModule(b, android_target, optimize, android_asset.image));
    abi_android.addImport("media_recording", recordingModule(b, android_target, optimize, math_android, android_asset.image));
    abi_android.addImport("photo", photoModule(b, android_target, optimize, android_asset.image));
    render_android.addImport("image", android_asset.image);
    abi_android.addImport("asset", android_asset.asset);
    if (gltf_android) |gm| abi_android.addImport("gltf", gm);
    const jni_module = b.createModule(.{
        .root_source_file = b.path("adapters/android/jni.zig"),
        .target = android_target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "abi", .module = abi_android },
            .{ .name = "screen_capture", .module = screenCaptureModule(b, android_target, optimize) },
        },
    });
    jni_module.link_libc = true;
    addNdkPaths(b, jni_module, sysroot, abi_triple);
    if (inference_android) {
        jni_module.link_libcpp = true;
        jni_module.linkLibrary(buildTfliteLib(b, android_target, optimize, flatc_android.?, libc_txt, null));
        jni_module.linkLibrary(buildXnnpackLib(b, android_target, optimize, libc_txt, null));
        jni_module.linkLibrary(buildAbseilLib(b, android_target, optimize, libc_txt));
        jni_module.linkLibrary(buildRuyLib(b, android_target, optimize, libc_txt));
        jni_module.linkLibrary(buildFarmhashLib(b, android_target, optimize, libc_txt));
        jni_module.linkLibrary(buildFlatbuffersLib(b, android_target, optimize, libc_txt));
        jni_module.linkLibrary(buildFft2dLib(b, android_target, optimize, libc_txt));
        jni_module.linkLibrary(buildCpuinfoLib(b, android_target, optimize, libc_txt));
        jni_module.linkLibrary(buildPthreadpoolLib(b, android_target, optimize, libc_txt));
        const beauty_archive = buildGpupixelLib(b, android_target, optimize, libc_txt);
        addNdkPaths(b, beauty_archive.root_module, sysroot, abi_triple);
        jni_module.linkLibrary(beauty_archive);
    }

    const bgfx_android = buildBgfxAndroid(b, android_target, optimize, sysroot);
    bgfx_android.setLibCFile(libc_txt);
    const so = b.addLibrary(.{ .name = "gosslens", .linkage = .dynamic, .root_module = jni_module });
    so.setLibCFile(libc_txt);
    jni_module.linkLibrary(bgfx_android);
    for ([_][]const u8{ "android", "log", "EGL", "GLESv3", "vulkan" }) |lib| {
        jni_module.linkSystemLibrary(lib, .{});
    }
    return so;
}

fn buildBgfxAndroid(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, sysroot: []const u8) *std.Build.Step.Compile {
    const lib = buildBgfxLib(b, target, optimize);
    lib.root_module.pic = true;
    addNdkPaths(b, lib.root_module, sysroot, androidTriple(target.result.cpu.arch));
    // Bionic annotates array parameters with nullability keywords that
    // clang rejects in C++ translation units; neutralizing the keywords
    // costs only the annotations.
    lib.root_module.addCMacro("_Nonnull", "");
    lib.root_module.addCMacro("_Nullable", "");
    return lib;
}

// The schema compiler from the pinned flatbuffers tree, built for the host
// to generate the inference runtime's schema headers at build time.
const TrackingCoreModules = struct {
    bundle: *std.Build.Module,
    detector: *std.Build.Module,
    sampler: *std.Build.Module,
    face: *std.Build.Module,
    hand: *std.Build.Module,
    pose: *std.Build.Module,
    pet: *std.Build.Module,
    pet_face: *std.Build.Module,
    object: *std.Build.Module,
    face_mesh_topology: *std.Build.Module,
    face_geometry: *std.Build.Module,
    tracker: *std.Build.Module,
};

// The pure tracking core for one target: geometry, decode, and sampling
// shared by the worker, the harness, and the export layer.
fn pngModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/png.zig"), .target = target, .optimize = optimize });
}

fn gifModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/gif.zig"), .target = target, .optimize = optimize });
}

fn materialModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/material/graph.zig"), .target = target, .optimize = optimize });
}

fn jpegModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/jpeg.zig"), .target = target, .optimize = optimize });
}

fn colorModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/color.zig"), .target = target, .optimize = optimize });
}

/// The WAVE reader the MCP server and the harness decode files through.
fn wavModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/wav.zig"), .target = target, .optimize = optimize });
}

fn audioAnalysisModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, fft_m: *std.Build.Module) *std.Build.Module {
    const m = b.createModule(.{ .root_source_file = b.path("core/media/audio_analysis.zig"), .target = target, .optimize = optimize });
    m.addImport("fft", fft_m);
    return m;
}

fn audioMixModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/audio_mix.zig"), .target = target, .optimize = optimize });
}

fn sfxModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/sfx.zig"), .target = target, .optimize = optimize });
}

fn flashModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/flash.zig"), .target = target, .optimize = optimize });
}

fn musicModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/music.zig"), .target = target, .optimize = optimize });
}

fn barcodeModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/barcode.zig"), .target = target, .optimize = optimize });
}

/// Memoized, because the memory plane seals through these primitives too and two
/// modules over one file collide the moment a compile pulls in both.
/// Whether the person running the build named an option on the command line.
/// The table moved from the builder onto its package, so the spelling is read
/// at compile time and only the one that exists is ever analysed.
fn userGaveOption(b: *std.Build, name: []const u8) bool {
    if (comptime @hasField(std.Build, "user_input_options")) return b.user_input_options.contains(name);
    return b.package.user_input_options.contains(name);
}

/// Where this build was invoked from. Moved onto the package alongside the
/// options table, and read the same way.
fn buildRoot(b: *std.Build) std.Build.Cache.Path {
    if (comptime @hasField(std.Build, "root")) return b.root;
    return b.package.root;
}

/// Modules memoized by name. The cache used to be the builder's own module
/// table, which is its business rather than ours: a compiler free to rename or
/// drop that field broke every memoized helper at once. This map is ours, so
/// the helpers below read the same on any compiler.
var memoized_modules: ?std.StringHashMap(*std.Build.Module) = null;

/// The module already memoized under `key`, where one is.
fn memoized(key: []const u8) ?*std.Build.Module {
    const map = memoized_modules orelse return null;
    return map.get(key);
}

/// The module registered under `key`, created from `options` the first time and
/// handed back after that. Two modules over one file collide the moment a
/// compile pulls in both, which is what the memo exists to stop.
fn memoModule(b: *std.Build, key: []const u8, options: std.Build.Module.CreateOptions) *std.Build.Module {
    if (memoized_modules == null) memoized_modules = std.StringHashMap(*std.Build.Module).init(b.allocator);
    if (memoized_modules.?.get(key)) |existing| return existing;
    const made = b.createModule(options);
    memoized_modules.?.put(key, made) catch @panic("out of memory memoizing a module");
    return made;
}

fn medialibModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-medialib-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    return memoModule(b, key, .{ .root_source_file = b.path("core/media/library.zig"), .target = target, .optimize = optimize });
}

fn qrModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/qr.zig"), .target = target, .optimize = optimize });
}

fn fftModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/fft.zig"), .target = target, .optimize = optimize });
}

fn instanceMatteModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/instance_matte.zig"), .target = target, .optimize = optimize });
}

/// The convolution layers both learned pictures are built from. One module, so
/// the same file is never claimed by two of them.
fn convModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-conv-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    return memoModule(b, key, .{
        .root_source_file = b.path("core/media/conv.zig"),
        .target = target,
        .optimize = optimize,
    });
}

fn wardrobeTransferModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const m = b.createModule(.{ .root_source_file = b.path("core/media/wardrobe_transfer.zig"), .target = target, .optimize = optimize });
    m.addImport("conv", convModule(b, target, optimize));
    return m;
}

fn identityFaceModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const m = b.createModule(.{ .root_source_file = b.path("core/media/identity_face.zig"), .target = target, .optimize = optimize });
    m.addImport("conv", convModule(b, target, optimize));
    return m;
}

fn voiceConvertModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/voice_convert.zig"), .target = target, .optimize = optimize });
}

fn formantModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, fft_m: *std.Build.Module) *std.Build.Module {
    const m = b.createModule(.{ .root_source_file = b.path("core/media/formant.zig"), .target = target, .optimize = optimize });
    m.addImport("fft", fft_m);
    return m;
}

fn pitchModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/media/pitch.zig"), .target = target, .optimize = optimize });
}

fn separateModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, fft_m: *std.Build.Module) *std.Build.Module {
    const m = b.createModule(.{ .root_source_file = b.path("core/media/separate.zig"), .target = target, .optimize = optimize });
    m.addImport("fft", fft_m);
    return m;
}

/// The automatic-edit core: the beat grid, shot split, cross-modal vibe, the
/// template format and the planner. Memoized per target and mode like the
/// media cores, since two modules over one file collide in a shared graph.
fn editModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, fft_m: *std.Build.Module) *std.Build.Module {
    const m = b.createModule(.{ .root_source_file = b.path("core/edit/edit.zig"), .target = target, .optimize = optimize });
    m.addImport("fft", fft_m);
    m.addImport("medialib", medialibModule(b, target, optimize));
    // The caption rail decodes a recogniser's output with the same greedy CTC
    // the frame reader uses rather than carrying a second copy of it.
    m.addImport("text", textModule(b, target, optimize));
    return m;
}

fn fingerprintModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, fft_m: *std.Build.Module) *std.Build.Module {
    const m = b.createModule(.{ .root_source_file = b.path("core/media/fingerprint.zig"), .target = target, .optimize = optimize });
    m.addImport("fft", fft_m);
    return m;
}

fn compositeLayoutModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/composite/layout.zig"), .target = target, .optimize = optimize });
}

fn geoModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-geo-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    if (memoized(key)) |existing| return existing;
    // A site reference reads the same sampled grid and perceptual hash the
    // content rail makes, so the place module reaches it as a named import
    // rather than carrying a second copy of the arithmetic.
    const module = memoModule(b, key, .{ .root_source_file = b.path("core/geo/geo.zig"), .target = target, .optimize = optimize });
    module.addImport("safety", safetyModule(b, target, optimize));
    return module;
}

fn worldMeshModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/geo/world_mesh.zig"), .target = target, .optimize = optimize });
}

fn fontModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/text/font.zig"), .target = target, .optimize = optimize });
}

fn strokeModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/stroke/stroke.zig"), .target = target, .optimize = optimize });
}

fn worldBoardModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("core/stroke/world_board.zig"), .target = target, .optimize = optimize });
}

// The rigid-body world: Jolt and its shim on targets we build it for,
// the honest stub elsewhere. Host-only until the lens physics nodes
// bring the device targets with them.
fn physicsModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, real: bool) *std.Build.Module {
    const module = b.createModule(.{
        .root_source_file = b.path(if (real) "adapters/physics/physics.zig" else "adapters/physics/physics_stub.zig"),
        .target = target,
        .optimize = optimize,
    });
    if (real) {
        module.link_libcpp = true;
        module.addIncludePath(b.path(".vendor/jolt"));
        addCTargetSysroot(b, module, target);
        module.addCSourceFile(.{
            .file = b.path("adapters/physics/jolt_shim.cpp"),
            .flags = joltFlags(b, target),
        });
        module.linkLibrary(buildJoltLib(b, target, optimize));
    }
    return module;
}

// QuickJS-ng's four-file minimal embed as a static library. No I/O layer
// (quickjs-libc.c) is compiled, so the interpreter has no way to touch the
// filesystem or network - the sandbox is by construction.
fn buildQuickjsLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const root = ".vendor/quickjs-ng";
    const module = b.createModule(.{ .target = target, .optimize = optimize });
    if (needsPic(target)) module.pic = true;
    module.link_libc = true;
    module.addIncludePath(b.path(root));
    addCTargetSysroot(b, module, target);
    // _GNU_SOURCE exposes clock_gettime, readlink, and pthread_condattr_setclock
    // on glibc; without it quickjs fails to compile on Linux (macOS declares
    // them unconditionally, so the gap only shows up on the CI runners).
    const flags = [_][]const u8{ "-std=c11", "-fno-sanitize=undefined", "-w", "-D_GNU_SOURCE" };
    const files = [_][]const u8{ "quickjs.c", "libregexp.c", "libunicode.c", "dtoa.c" };
    for (files) |file| {
        module.addCSourceFile(.{ .file = b.path(b.fmt("{s}/{s}", .{ root, file })), .flags = &flags });
    }
    return b.addLibrary(.{ .name = "quickjs", .linkage = .static, .root_module = module });
}

/// The blob the renderer reads a packed asset out of. Memoized so one compile
/// never pulls in two modules over the same file.
fn blobModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-blob-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    return memoModule(b, key, .{
        .root_source_file = b.path("adapters/bgfx/blob.zig"),
        .target = target,
        .optimize = optimize,
    });
}

/// Weighted similarity fitting, which the shared-anchor solve reads through the
/// math module and its own tests read directly.
fn fitModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-fit-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    return memoModule(b, key, .{
        .root_source_file = b.path("core/math/fit.zig"),
        .target = target,
        .optimize = optimize,
    });
}

/// Navigation over the submitted world mesh: the walkable triangles, their
/// adjacency, and the search that routes between two points on them.
fn navmeshModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-navmesh-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    return memoModule(b, key, .{
        .root_source_file = b.path("core/nav/navmesh.zig"),
        .target = target,
        .optimize = optimize,
    });
}

/// Spatial semantics: what a plane is, and the placement questions asked of it.
/// The image-effect host and the published headers it speaks. Translated once
/// per target and memoised, because both the engine and the host's own tests
/// read the same structures.
fn fxHeaders(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.TranslateC {
    // The published headers reach only for limits.h, and a system limits.h
    // chains on into whatever sysroot the host has: on a Linux runner the
    // host's own for an Android slice. A shim answers the two limits they
    // use from the compiler's constants, so no libc is linked or searched.
    const headers = b.addTranslateC(.{
        .root_source_file = b.path("core/fx/openfx_c.h"),
        .target = target,
        .optimize = optimize,
        .link_libc = false,
    });
    headers.addIncludePath(b.path("core/fx/shim"));
    headers.addIncludePath(b.path(".vendor/openfx/include"));
    return headers;
}

fn fxHostModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-fx-host-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    if (memoized(key)) |existing| return existing;
    const module = memoModule(b, key, .{
        .root_source_file = b.path("core/fx/fx_host.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "ofx_c", .module = fxHeaders(b, target, optimize).createModule() }},
    });
    // The suite's variadic entries are read in C, which reads them on every
    // target this engine builds for.
    module.addCSourceFile(.{ .file = b.path("core/fx/fx_varargs.c"), .flags = &.{ "-std=c99", "-fno-sanitize=undefined" } });
    return module;
}

fn spatialModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, math: *std.Build.Module) *std.Build.Module {
    const key = b.fmt("goss-spatial-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    return memoModule(b, key, .{
        .root_source_file = b.path("core/spatial/spatial.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "math", .module = math }},
    });
}

/// The memory plane: the navigable graph over the embeddings and the exact
/// search it is measured against.
fn memoryModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-memory-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    if (memoized(key)) |existing| return existing;
    const module = memoModule(b, key, .{
        .root_source_file = b.path("core/memory/memory.zig"),
        .target = target,
        .optimize = optimize,
    });
    // The vault primitives already exist in the media library; the memory plane
    // seals through them rather than growing a second cipher.
    module.addImport("library", medialibModule(b, target, optimize));
    return module;
}

/// Screen capture, per target. ScreenCaptureKit on Apple, which is also the
/// desktop harness path, so the proof runs where the suite runs. MediaProjection
/// on Android, whose consent dialog only an Activity can show, so the SDK drives
/// the grant and feeds the frames. The web uses getDisplayMedia in its own SDK.
fn screenCaptureModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-screen-capture-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    if (memoized(key)) |existing| return existing;
    // macOS alone, not every apple target: ScreenCaptureKit does not exist on iOS, and
    // an iPhone's screen is only readable from a broadcast extension out of process, so
    // there is no in-process backend for the engine to call there.
    const is_macos = target.result.os.tag == .macos;
    // Zig master folded androideabi into android; a build.zig that names the
    // old tag refuses to parse there, so the check asks the enum what it has.
    const is_android = target.result.abi == .android or (@hasField(std.Target.Abi, "androideabi") and target.result.abi == @field(std.Target.Abi, "androideabi"));
    // Every host that has a screen API this engine can reach gets its own backend.
    // The stub is for a target with none, which is now wasm alone.
    const root_file = if (is_macos)
        "adapters/screen/screen_capture.zig"
    else if (is_android)
        "adapters/screen/screen_capture_android.zig"
    else if (target.result.os.tag == .linux)
        "adapters/screen/screen_capture_linux.zig"
    else if (target.result.os.tag == .windows)
        "adapters/screen/screen_capture_windows.zig"
    else
        "adapters/screen/screen_capture_stub.zig";
    const module = memoModule(b, key, .{
        .root_source_file = b.path(root_file),
        .target = target,
        .optimize = optimize,
    });
    if (target.result.os.tag == .linux) {
        // dlopen and getenv come from libc, which is how both Linux backends reach
        // the desktop's own libraries without this build needing their headers.
        module.link_libc = true;
    }
    if (is_macos) {
        module.addCSourceFile(.{
            .file = b.path("adapters/screen/screen_capture_apple.mm"),
            .flags = &.{ "-std=c++17", "-fobjc-arc", "-fno-sanitize=undefined" },
        });
        module.link_libcpp = true;
        module.linkFramework("Foundation", .{});
        module.linkFramework("CoreMedia", .{});
        module.linkFramework("CoreVideo", .{});
        module.linkFramework("ScreenCaptureKit", .{});
    }
    return module;
}

/// Screens as a source: the surface geometry, the coordinate mapping that puts
/// an agent's point on a real pixel, and the structured layer the platform knows.
fn screenModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-screen-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    return memoModule(b, key, .{
        .root_source_file = b.path("core/screen/screen.zig"),
        .target = target,
        .optimize = optimize,
    });
}

/// The text rail: region geometry, detector post-processing, rectification and
/// recognition. Memoized like the other core modules, because two modules over
/// one file collide the moment a compile pulls in both.
fn textModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-text-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    return memoModule(b, key, .{
        .root_source_file = b.path("core/text/text.zig"),
        .target = target,
        .optimize = optimize,
    });
}

/// The text pipeline takes the compile's own ml_infer rather than building a
/// second module over the engine file: two modules over one file collide the
/// moment a compile pulls in both, which this repo has hit before.
fn textInferModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, ml_infer_mod: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("adapters/tracking/text_infer.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "text", .module = textModule(b, target, optimize) },
            .{ .name = "ml_infer", .module = ml_infer_mod },
        },
    });
}

fn safetyModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-safety-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    return memoModule(b, key, .{
        .root_source_file = b.path("core/safety/safety.zig"),
        .target = target,
        .optimize = optimize,
    });
}

fn perceptionModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-perception-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    return memoModule(b, key, .{
        .root_source_file = b.path("core/perception/perception.zig"),
        .target = target,
        .optimize = optimize,
    });
}

/// One math module for the emscripten target, shared by every step that builds for it. The
/// module helpers below memoize on target and optimize alone, so they bind to whichever math
/// their first caller passed; a second math over the same file then makes one compile hold two
/// roots for it, which zig refuses.
fn emMathModule(b: *std.Build, em_target: std.Build.ResolvedTarget) *std.Build.Module {
    const key = "goss-math-emscripten-small";
    return memoModule(b, key, .{
        .root_source_file = b.path("core/math/math.zig"),
        .target = em_target,
        .optimize = .small,
    });
}

fn mediaCoreModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, math: *std.Build.Module) *std.Build.Module {
    const key = b.fmt("goss-media-core-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    if (memoized(key)) |existing| return existing;
    const module = memoModule(b, key, .{
        .root_source_file = b.path("core/media/media.zig"),
        .target = target,
        .optimize = optimize,
    });
    // The caller's own math module, not a second one over the same files: two
    // modules across one file collide the moment a compile pulls in both.
    module.addImport("math", math);
    return module;
}

/// The stderr silencer the two deliberate-failure tests use. See
/// core/diag/quiet.zig for why a log on stderr fails a test step. Memoized per
/// target and mode: two modules over one file collide in a shared graph, which
/// the abi module's own test hit the moment both its importers made their own.
fn quietModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const key = b.fmt("goss-quiet-{s}-{s}", .{ target.result.zigTriple(b.allocator) catch "t", @tagName(optimize) });
    if (memoized(key)) |existing| return existing;
    const module = memoModule(b, key, .{
        .root_source_file = b.path("core/diag/quiet.zig"),
        .target = target,
        .optimize = optimize,
    });
    // dup, dup2 and open are libc. macOS links it whatever a module declares, so
    // this compiled here and failed on the linux lane, which is the whole reason
    // that lane exists.
    module.link_libc = true;
    return module;
}

fn scriptModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, real: bool) *std.Build.Module {
    const module = b.createModule(.{
        .root_source_file = b.path(if (real) "adapters/script/script.zig" else "adapters/script/script_stub.zig"),
        .target = target,
        .optimize = optimize,
    });
    if (real) {
        module.addImport("quiet", quietModule(b, target, optimize));
        module.link_libc = true;
        module.addIncludePath(b.path(".vendor/quickjs-ng"));
        addCTargetSysroot(b, module, target);
        module.addCSourceFile(.{
            .file = b.path("adapters/script/qjs_shim.c"),
            .flags = &.{ "-std=c11", "-fno-sanitize=undefined" },
        });
        module.linkLibrary(buildQuickjsLib(b, target, optimize));
    }
    return module;
}

// Lens audio playback: miniaudio compiled with no device backends
// (MA_NO_DEVICE_IO) so the engine only decodes and mixes, deterministic and
// hardware-free; the SDK pulls the mixed PCM and routes it to the platform.
// _GNU_SOURCE for the same glibc reason quickjs needs it.
fn audioPlaybackModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, real: bool) *std.Build.Module {
    const module = b.createModule(.{
        .root_source_file = b.path(if (real) "adapters/audio/audio_playback.zig" else "adapters/audio/audio_playback_stub.zig"),
        .target = target,
        .optimize = optimize,
    });
    if (real) {
        module.link_libc = true;
        module.addIncludePath(b.path(".vendor/miniaudio"));
        addCTargetSysroot(b, module, target);
        module.addCSourceFile(.{
            .file = b.path("adapters/audio/ma_shim.c"),
            .flags = &.{ "-std=c11", "-fno-sanitize=undefined", "-w", "-DMA_NO_DEVICE_IO", "-D_GNU_SOURCE" },
        });
    }
    return module;
}

// The particle sim is pure Zig with no vendor, so it is real on every target.
fn particlesModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("core/particles/particles.zig"),
        .target = target,
        .optimize = optimize,
    });
}

fn gestureModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("core/input/gesture.zig"),
        .target = target,
        .optimize = optimize,
    });
}

fn logicModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, trigger_module: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("core/lens/logic.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "trigger", .module = trigger_module }},
    });
}

fn sphModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("core/particles/sph.zig"),
        .target = target,
        .optimize = optimize,
    });
}

// Platform photo encoding: the formats phones actually save, produced
// by the platform's own encoders; targets without a landed backend get
// the stub, which reports the capability honestly absent.
fn photoModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, image_module: ?*std.Build.Module) *std.Build.Module {
    const apple = target.result.os.tag == .macos or target.result.os.tag == .ios;
    // Android encodes HEIC through AMediaCodec + AMediaMuxer's HEIF output
    // and converts RGBA to NV12 through the image adapter, so it needs that
    // module; without it (every other caller) the stub stands in and HEIC
    // reports unsupported while the engine's own JPEG encoder still serves.
    const android = target.result.abi.isAndroid() and image_module != null;
    const root = if (apple)
        "adapters/image/photo.zig"
    else if (android)
        "adapters/image/photo_android.zig"
    else
        "adapters/image/photo_stub.zig";
    const module = b.createModule(.{
        .root_source_file = b.path(root),
        .target = target,
        .optimize = optimize,
    });
    if (android) module.addImport("image", image_module.?);
    if (apple) {
        module.addCSourceFile(.{
            .file = b.path("adapters/image/photo_apple.mm"),
            .flags = &.{ "-std=c++17", "-fobjc-arc", "-fno-sanitize=undefined" },
        });
        module.link_libcpp = true;
        module.linkFramework("CoreGraphics", .{});
        module.linkFramework("ImageIO", .{});
        module.linkFramework("Foundation", .{});
        if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    }
    if (android) {
        if (ndkSysroot(b)) |sysroot| addNdkPaths(b, module, sysroot, androidTriple(target.result.cpu.arch));
        module.addCMacro("_Nonnull", "");
        module.addCMacro("_Nullable", "");
        module.linkSystemLibrary("mediandk", .{});
        module.linkSystemLibrary("android", .{});
        attachC(b, module, "c", "adapters/image/photo_android_c.h");
    }
    return module;
}

// Video decode rides the platform's own hardware decoder, streaming a
// file's frames one at a time so a live texture pulls the next in O(1).
// Targets without a landed backend get the deterministic synthetic
// clip, so the playback path still runs and tests.
fn mediaVideoModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, image_module: ?*std.Build.Module) *std.Build.Module {
    const apple = target.result.os.tag == .macos or target.result.os.tag == .ios;
    // Android decodes through AMediaExtractor + AMediaCodec and converts the
    // codec's YUV output to BGRA through the image adapter, so it needs that
    // module; without it (every other caller) the stub stands in.
    const android = target.result.abi.isAndroid() and image_module != null;
    const root = if (apple)
        "adapters/media/video.zig"
    else if (android)
        "adapters/media/video_android.zig"
    else
        "adapters/media/video_stub.zig";
    const module = b.createModule(.{
        .root_source_file = b.path(root),
        .target = target,
        .optimize = optimize,
    });
    if (apple) module.addImport("quiet", quietModule(b, target, optimize));
    if (android) {
        module.addImport("image", image_module.?);
        if (ndkSysroot(b)) |sysroot| addNdkPaths(b, module, sysroot, androidTriple(target.result.cpu.arch));
        module.addCMacro("_Nonnull", "");
        module.addCMacro("_Nullable", "");
        attachC(b, module, "c", "adapters/media/video_android_c.h");
    }
    if (apple) {
        module.addCSourceFile(.{
            .file = b.path("adapters/media/video_apple.mm"),
            .flags = &.{ "-std=c++17", "-fobjc-arc", "-fno-sanitize=undefined" },
        });
        module.link_libcpp = true;
        module.linkFramework("AVFoundation", .{});
        module.linkFramework("CoreMedia", .{});
        module.linkFramework("CoreVideo", .{});
        module.linkFramework("Foundation", .{});
        if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    }
    return module;
}

// Video recording rides the platform's own encoder and muxer; targets
// without a landed backend get the stub, which reports the capability
// honestly absent rather than pretending.
fn recordingModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, math: *std.Build.Module, image_module: ?*std.Build.Module) *std.Build.Module {
    const apple = target.result.os.tag == .macos or target.result.os.tag == .ios;
    // Android converts an export's cpu frames to NV12 through the image
    // adapter, the kit's one conversion authority, so the backend needs that
    // module; without it the stub stands in and reports the absence.
    const android = target.result.abi.isAndroid() and image_module != null;
    const root = if (apple)
        "adapters/media/recording.zig"
    else if (android)
        "adapters/media/recording_android.zig"
    else
        "adapters/media/recording_stub.zig";
    const module = b.createModule(.{
        .root_source_file = b.path(root),
        .target = target,
        .optimize = optimize,
    });
    // Every recording backend declares its capability through the core contract
    // rather than exporting its own codec enum as the vocabulary.
    module.addImport("media", mediaCoreModule(b, target, optimize, math));
    module.addImport("perception", perceptionModule(b, target, optimize));
    module.addImport("safety", safetyModule(b, target, optimize));
    if (android) {
        module.addImport("image", image_module.?);
        // Translation-only sysroot includes: link_libc here would mix
        // zig's bundled bionic headers with the sysroot's and conflict;
        // libc itself links at the shared-library level.
        if (ndkSysroot(b)) |sysroot| addNdkPaths(b, module, sysroot, androidTriple(target.result.cpu.arch));
        module.addCMacro("_Nonnull", "");
        module.addCMacro("_Nullable", "");
        module.linkSystemLibrary("mediandk", .{});
        module.linkSystemLibrary("android", .{});
        attachC(b, module, "c", "adapters/media/recording_android_c.h");
    }
    if (apple) {
        module.addCSourceFile(.{
            .file = b.path("adapters/media/recording_apple.mm"),
            .flags = &.{ "-std=c++17", "-fobjc-arc", "-fno-sanitize=undefined" },
        });
        module.link_libcpp = true;
        module.linkFramework("AVFoundation", .{});
        module.linkFramework("CoreMedia", .{});
        module.linkFramework("CoreVideo", .{});
        module.linkFramework("Metal", .{});
        module.linkFramework("Foundation", .{});
        if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    }
    return module;
}

/// The tracking cores for the emscripten target, built once and shared. trackingCoreModules
/// makes fresh modules on every call, so the two emscripten step builders would otherwise hold
/// a sampler and a detector each over the same files, which zig refuses in one compile.
var em_tracking_cores: ?TrackingCoreModules = null;
fn emTrackingCores(b: *std.Build, em_target: std.Build.ResolvedTarget, math_em: *std.Build.Module) TrackingCoreModules {
    if (em_tracking_cores) |cores| return cores;
    const cores = trackingCoreModules(b, em_target, .small, math_em);
    em_tracking_cores = cores;
    return cores;
}

fn trackingCoreModules(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, math_module: *std.Build.Module) TrackingCoreModules {
    const bundle_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/bundle.zig"),
        .target = target,
        .optimize = optimize,
    });
    const detector_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/detector.zig"),
        .target = target,
        .optimize = optimize,
    });
    const sampler_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/sampler.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "math", .module = math_module }},
    });
    const face_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/face.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sampler", .module = sampler_module },
            .{ .name = "detector", .module = detector_module },
        },
    });
    const hand_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/hand.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sampler", .module = sampler_module },
            .{ .name = "detector", .module = detector_module },
        },
    });
    const pose_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/pose.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sampler", .module = sampler_module },
            .{ .name = "detector", .module = detector_module },
        },
    });
    const pet_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/pet.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "sampler", .module = sampler_module }},
    });
    const pet_face_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/pet_face.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "sampler", .module = sampler_module }, .{ .name = "pet", .module = pet_module } },
    });
    const object_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/object.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "sampler", .module = sampler_module }, .{ .name = "pet", .module = pet_module } },
    });
    const face_mesh_topology_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/face_mesh_topology.zig"),
        .target = target,
        .optimize = optimize,
    });
    const face_geometry_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/face_geometry.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "math", .module = math_module }},
    });
    const tracker_module = b.createModule(.{
        .root_source_file = b.path("core/tracking/tracker.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sampler", .module = sampler_module },
            .{ .name = "face", .module = face_module },
        },
    });
    return .{
        .bundle = bundle_module,
        .detector = detector_module,
        .sampler = sampler_module,
        .face = face_module,
        .hand = hand_module,
        .pose = pose_module,
        .pet = pet_module,
        .pet_face = pet_face_module,
        .object = object_module,
        .face_mesh_topology = face_mesh_topology_module,
        .face_geometry = face_geometry_module,
        .tracker = tracker_module,
    };
}

const AssetModules = struct {
    image: *std.Build.Module,
    asset: *std.Build.Module,
};

// cgltf compiles as C linked against a target's libc, the same reason
// lodepng below needs its own per-target instance rather than one
// shared module - math has no C dependency so the one shared
// math_module is fine to reuse across every target.
fn gltfModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, math_module: *std.Build.Module) *std.Build.Module {
    const m = b.createModule(.{
        .root_source_file = b.path("adapters/gltf/gltf.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "math", .module = math_module }},
    });
    m.addIncludePath(b.path(".vendor/cgltf"));
    m.addCSourceFile(.{
        .file = b.path("adapters/gltf/cgltf_impl.c"),
        .flags = &.{ "-std=c99", "-fno-sanitize=undefined" },
    });
    m.link_libc = true;
    addCTargetSysroot(b, m, target);
    attachC(b, m, "c", "adapters/gltf/gltf_c.h");
    return m;
}

// A real PNG decoder plus the off-thread loader built on it, for one
// target - each needs its own instance the same way the tracking core
// does, since lodepng (and, for the model loader, cgltf) compiles as C
// linked against that target's libc. gltf_module is optional only
// because a caller might not have vendor-synced cgltf yet; every real
// target passes one.
fn realAssetModules(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, gltf_module: ?*std.Build.Module) AssetModules {
    const image_module = b.createModule(.{
        .root_source_file = b.path("adapters/image/image.zig"),
        .target = target,
        .optimize = optimize,
    });
    image_module.addIncludePath(b.path(".vendor/bimg/3rdparty/lodepng"));
    image_module.addIncludePath(b.path(".vendor/libyuv/include"));
    image_module.addCSourceFile(.{
        .file = b.path("harness/lodepng_impl.c"),
        .flags = &.{ "-std=c99", "-fno-sanitize=undefined" },
    });
    image_module.link_libc = true;
    image_module.linkLibrary(buildLibyuvLib(b, target, optimize, null));
    addCTargetSysroot(b, image_module, target);
    attachC(b, image_module, "c", "adapters/image/image_c.h");
    const asset_module = b.createModule(.{
        .root_source_file = b.path("adapters/asset/asset.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "image", .module = image_module }},
    });
    if (gltf_module) |gm| asset_module.addImport("gltf", gm);
    return .{ .image = image_module, .asset = asset_module };
}

fn imageStubModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("adapters/image/image_stub.zig"),
        .target = target,
        .optimize = optimize,
    });
}

fn assetStubModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, image_module: *std.Build.Module, gltf_module: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("adapters/asset/asset_stub.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "image", .module = image_module },
            .{ .name = "gltf", .module = gltf_module },
        },
    });
}

fn gltfStubModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, math_module: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("adapters/gltf/gltf_stub.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "math", .module = math_module }},
    });
}

fn beautyStubModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, face_module: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("adapters/beauty/beauty_stub.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "face", .module = face_module }},
    });
}

fn trackingStubModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, face_module: *std.Build.Module, hand_module: *std.Build.Module, pose_module: *std.Build.Module, pet_module: *std.Build.Module, pet_face_module: *std.Build.Module, object_module: *std.Build.Module, math_module: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("adapters/tracking/tracking_stub.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "face", .module = face_module },
            .{ .name = "hand", .module = hand_module },
            .{ .name = "pose", .module = pose_module },
            .{ .name = "pet", .module = pet_module },
            .{ .name = "pet_face", .module = pet_face_module },
            .{ .name = "object", .module = object_module },
            .{ .name = "math", .module = math_module },
        },
    });
}

fn segmentationStubModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, math_module: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("adapters/tracking/segmentation_stub.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{.{ .name = "math", .module = math_module }},
    });
}

fn mlTensorModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("core/tracking/ml_tensor.zig"),
        .target = target,
        .optimize = optimize,
    });
}

fn onnxModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("adapters/tracking/onnx.zig"),
        .target = target,
        // The kernels keep their safety checks but run optimized in a debug
        // build: unoptimized they turn a one-second inference into a minute,
        // which no proof over a real model can wait for.
        .optimize = if (optimize == .debug) .safe else optimize,
    });
}

/// The shared inference engine over both backends, taking the variant's runtime
/// module and a fresh onnx module.
fn mlEngineModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, runtime_mod: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("adapters/tracking/ml_engine.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "runtime", .module = runtime_mod },
            .{ .name = "onnx", .module = onnxModule(b, target, optimize) },
        },
    });
}

/// The shared camera-square sampling, over the variant's sampler and engine.
fn mlSampleModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, sampler_mod: *std.Build.Module, ml_engine_mod: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("adapters/tracking/ml_sample.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sampler", .module = sampler_mod },
            .{ .name = "ml_engine", .module = ml_engine_mod },
        },
    });
}

/// The diffusion restyle worker over the shared engine, sampling, and schedule.
/// Returns the worker module; the schedule and core live under it.
fn diffusionModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, ml_engine_mod: *std.Build.Module, ml_sample_mod: *std.Build.Module, sampler_mod: *std.Build.Module, math_mod: *std.Build.Module, ml_tensor_mod: *std.Build.Module, sync: bool) *std.Build.Module {
    const schedule_mod = b.createModule(.{
        .root_source_file = b.path("core/tracking/diffusion_schedule.zig"),
        .target = target,
        .optimize = optimize,
    });
    const optical_flow_mod = b.createModule(.{
        .root_source_file = b.path("core/tracking/optical_flow.zig"),
        .target = target,
        .optimize = optimize,
    });
    const core_mod = b.createModule(.{
        .root_source_file = b.path("adapters/tracking/diffusion_core.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "ml_engine", .module = ml_engine_mod },
            .{ .name = "ml_sample", .module = ml_sample_mod },
            .{ .name = "sampler", .module = sampler_mod },
            .{ .name = "diffusion_schedule", .module = schedule_mod },
            .{ .name = "optical_flow", .module = optical_flow_mod },
            .{ .name = "ml_tensor", .module = ml_tensor_mod },
        },
    });
    return b.createModule(.{
        .root_source_file = b.path(if (sync) "adapters/tracking/diffusion_sync.zig" else "adapters/tracking/diffusion.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "diffusion_core", .module = core_mod },
            .{ .name = "math", .module = math_mod },
            .{ .name = "sampler", .module = sampler_mod },
            .{ .name = "ml_tensor", .module = ml_tensor_mod },
        },
    });
}

/// The diffusion rail over the onnx-only chain, for a target with no vendored
/// TFLite tree. The restyle nets that matter are ONNX, and the engine that runs
/// them is pure Zig, so a refusal here would be a choice rather than a limit.
fn diffusionOnnxModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, math_mod: *std.Build.Module, ml_tensor_mod: *std.Build.Module, sampler_mod: *std.Build.Module) *std.Build.Module {
    const chain = syncMlChain(b, target, optimize, sampler_mod);
    return diffusionModule(b, target, optimize, chain.engine, chain.sample, sampler_mod, math_mod, ml_tensor_mod, false);
}

fn diffusionStubModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, math_mod: *std.Build.Module, ml_tensor_mod: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("adapters/tracking/diffusion_stub.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "math", .module = math_mod },
            .{ .name = "ml_tensor", .module = ml_tensor_mod },
        },
    });
}

/// The real inference core over the pure-Zig ONNX engine with the TFLite backend
/// stubbed, so a .tflite model degrades to an inert node rather than dragging the
/// C++ runtime into a build that cannot host it, or has not vendored it.
const SyncMlChain = struct { engine: *std.Build.Module, sample: *std.Build.Module };

/// The onnx-only engine chain: the web rails ride it because they have no
/// threads, and every build without the vendored TFLite tree rides it because
/// refusing a model the engine can run is worse than running it.
fn syncMlChain(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, sampler_mod: *std.Build.Module) SyncMlChain {
    // Memoized, because two rails share this chain on the same target now and two
    // modules over one file in one compile is the collision the module rule names.
    // The sampler is part of the key: a chain handed another sampler of the same
    // file is another chain, or a rail inherits a second sampler it never asked for.
    const triple = target.result.zigTriple(b.allocator) catch "t";
    const engine_key = b.fmt("goss-onnx-engine-{s}-{s}-{x}", .{ triple, @tagName(optimize), @intFromPtr(sampler_mod) });
    const sample_key = b.fmt("goss-onnx-sample-{s}-{s}-{x}", .{ triple, @tagName(optimize), @intFromPtr(sampler_mod) });
    if (memoized(engine_key)) |engine| {
        return .{ .engine = engine, .sample = memoized(sample_key).? };
    }
    const runtime_stub = memoModule(b, b.fmt("goss-onnx-runtime-stub-{s}-{s}", .{ triple, @tagName(optimize) }), .{
        .root_source_file = b.path("adapters/tracking/runtime_stub.zig"),
        .target = target,
        .optimize = optimize,
    });
    const engine = memoModule(b, engine_key, .{
        .root_source_file = b.path("adapters/tracking/ml_engine.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "runtime", .module = runtime_stub },
            .{ .name = "onnx", .module = onnxModule(b, target, optimize) },
        },
    });
    const sample = memoModule(b, sample_key, .{
        .root_source_file = b.path("adapters/tracking/ml_sample.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sampler", .module = sampler_mod },
            .{ .name = "ml_engine", .module = engine },
        },
    });
    return .{ .engine = engine, .sample = sample };
}

fn mlInferSyncModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, math_mod: *std.Build.Module, ml_tensor_mod: *std.Build.Module, sampler_mod: *std.Build.Module, chain: SyncMlChain) *std.Build.Module {
    const engine = chain.engine;
    const sample = chain.sample;
    const core = b.createModule(.{
        .root_source_file = b.path("adapters/tracking/ml_infer_core.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "ml_engine", .module = engine },
            .{ .name = "ml_sample", .module = sample },
            .{ .name = "sampler", .module = sampler_mod },
            .{ .name = "ml_tensor", .module = ml_tensor_mod },
        },
    });
    return b.createModule(.{
        .root_source_file = b.path("adapters/tracking/ml_infer_sync.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "math", .module = math_mod },
            .{ .name = "sampler", .module = sampler_mod },
            .{ .name = "ml_tensor", .module = ml_tensor_mod },
            .{ .name = "ml_infer_core", .module = core },
        },
    });
}

/// The threaded byo-ml rail over the onnx-only chain, for a target that has
/// threads and no vendored TFLite tree. Everything an ONNX model needs is here;
/// only a .tflite model degrades.
fn mlInferOnnxModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, math_mod: *std.Build.Module, ml_tensor_mod: *std.Build.Module, sampler_mod: *std.Build.Module) *std.Build.Module {
    const chain = syncMlChain(b, target, optimize, sampler_mod);
    const core = b.createModule(.{
        .root_source_file = b.path("adapters/tracking/ml_infer_core.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "ml_engine", .module = chain.engine },
            .{ .name = "ml_sample", .module = chain.sample },
            .{ .name = "sampler", .module = sampler_mod },
            .{ .name = "ml_tensor", .module = ml_tensor_mod },
        },
    });
    return b.createModule(.{
        .root_source_file = b.path("adapters/tracking/ml_infer.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "sampler", .module = sampler_mod },
            .{ .name = "math", .module = math_mod },
            .{ .name = "ml_tensor", .module = ml_tensor_mod },
            .{ .name = "ml_infer_core", .module = core },
        },
    });
}

fn mlInferStubModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, math_module: *std.Build.Module, ml_tensor_mod: *std.Build.Module) *std.Build.Module {
    return b.createModule(.{
        .root_source_file = b.path("adapters/tracking/ml_infer_stub.zig"),
        .target = target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "math", .module = math_module },
            .{ .name = "ml_tensor", .module = ml_tensor_mod },
        },
    });
}

fn listFilesRecursive(b: *std.Build, dir_path: []const u8, suffix: []const u8, exclude: []const []const u8, out: *std.ArrayList([]const u8)) void {
    var dir = openDirFromRoot(b, dir_path) orelse return;
    defer dir.close(b.graph.io);
    var it = dir.iterate();
    while (it.next(b.graph.io) catch return) |entry| {
        const child = b.fmt("{s}/{s}", .{ dir_path, entry.name });
        switch (entry.kind) {
            .directory => listFilesRecursive(b, child, suffix, exclude, out),
            .file => {
                if (!std.mem.endsWith(u8, entry.name, suffix)) continue;
                var banned = false;
                for (exclude) |pattern| {
                    if (std.mem.indexOf(u8, child, pattern) != null) {
                        banned = true;
                        break;
                    }
                }
                if (!banned) out.append(b.allocator, child) catch @panic("oom");
            },
            else => {},
        }
    }
}

// Abseil from the pinned tree: every runtime library source, tests and
// tooling excluded, one static archive.
fn buildAbseilLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, libc: ?std.Build.LazyPath) *std.Build.Step.Compile {
    const module = b.createModule(.{ .target = target, .optimize = optimize });
    module.link_libcpp = true;
    if (needsPic(target)) module.pic = true;
    if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    if (target.result.cpu.arch.isWasm()) module.addIncludePath(b.path("adapters/tracking/wasi_std"));
    module.addIncludePath(b.path(".vendor/abseil"));
    var sources: std.ArrayList([]const u8) = .empty;
    var absl_excludes: std.ArrayList([]const u8) = .empty;
    absl_excludes.appendSlice(b.allocator, &.{
        "_test",     "test_",         "_benchmark",                      "benchmark",           "_mock",   "mock_",          "matchers",
        "test_util", "print_hash_of", "gaussian_distribution_gentables", "pool_urbg_gentables", "_win.cc", "_emscripten.cc",
    }) catch @panic("oom");
    // No signals to install a handler for on the web target.
    if (target.result.cpu.arch.isWasm()) {
        absl_excludes.append(b.allocator, "failure_signal_handler.cc") catch @panic("oom");
        module.addCMacro("_WASI_EMULATED_SIGNAL", "1");
        module.addCMacro("_WASI_EMULATED_MMAN", "1");
    }
    listFilesRecursive(b, ".vendor/abseil/absl", ".cc", absl_excludes.items, &sources);
    std.mem.sort([]const u8, sources.items, {}, struct {
        fn lessThan(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lessThan);
    var flags: std.ArrayList([]const u8) = .empty;
    flags.appendSlice(b.allocator, &.{ "-std=c++17", "-fno-exceptions", "-fno-sanitize=undefined", "-w" }) catch @panic("oom");
    // The container internals include the bmi2 intrinsics header directly,
    // which this compiler only accepts by way of immintrin.
    if (target.result.cpu.arch == .x86_64) {
        flags.appendSlice(b.allocator, &.{ "-include", fromRoot(b, "adapters/tracking/x86_intrin.h") }) catch @panic("oom");
    }
    for (sources.items) |file| {
        module.addCSourceFile(.{ .file = b.path(file), .flags = flags.items });
    }
    const lib = b.addLibrary(.{ .name = "absl", .linkage = .static, .root_module = module });
    if (libc) |file| lib.setLibCFile(file);
    return lib;
}

fn buildCpuinfoLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, libc: ?std.Build.LazyPath) *std.Build.Step.Compile {
    const module = b.createModule(.{ .target = target, .optimize = optimize });
    module.link_libc = true;
    if (needsPic(target)) module.pic = true;
    if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    module.addIncludePath(b.path(".vendor/cpuinfo/include"));
    module.addIncludePath(b.path(".vendor/cpuinfo/src"));
    const flags = [_][]const u8{ "-std=c99", "-fno-sanitize=undefined", "-w", "-D_GNU_SOURCE", "-DCPUINFO_LOG_LEVEL=2" };
    var files: std.ArrayList([]const u8) = .empty;
    for ([_][]const u8{ "api.c", "cache.c", "init.c", "log.c" }) |file| {
        files.append(b.allocator, b.fmt(".vendor/cpuinfo/src/{s}", .{file})) catch @panic("oom");
    }
    const os = target.result.os.tag;
    const arch = target.result.cpu.arch;
    if (arch == .x86_64) {
        for ([_][]const u8{
            "x86/init.c",                "x86/info.c",       "x86/vendor.c",
            "x86/uarch.c",               "x86/name.c",       "x86/topology.c",
            "x86/isa.c",                 "x86/cache/init.c", "x86/cache/descriptor.c",
            "x86/cache/deterministic.c",
        }) |file| {
            files.append(b.allocator, b.fmt(".vendor/cpuinfo/src/{s}", .{file})) catch @panic("oom");
        }
        if (os == .linux) {
            for ([_][]const u8{
                "linux/cpulist.c",  "linux/multiline.c",   "linux/processors.c", "linux/smallfile.c",
                "x86/linux/init.c", "x86/linux/cpuinfo.c",
            }) |file| {
                files.append(b.allocator, b.fmt(".vendor/cpuinfo/src/{s}", .{file})) catch @panic("oom");
            }
        } else if (os == .macos or os == .ios) {
            // The x86 simulator is an iOS target on a Mach kernel, so it
            // reads its processors the way the Mac does.
            for ([_][]const u8{ "mach/topology.c", "x86/mach/init.c" }) |file| {
                files.append(b.allocator, b.fmt(".vendor/cpuinfo/src/{s}", .{file})) catch @panic("oom");
            }
        }
    } else if (os == .macos or os == .ios) {
        for ([_][]const u8{ "mach/topology.c", "arm/cache.c", "arm/uarch.c", "arm/mach/init.c" }) |file| {
            files.append(b.allocator, b.fmt(".vendor/cpuinfo/src/{s}", .{file})) catch @panic("oom");
        }
    } else if (os == .linux) {
        for ([_][]const u8{
            "linux/cpulist.c",         "linux/multiline.c", "linux/processors.c",  "linux/smallfile.c",
            "arm/cache.c",             "arm/uarch.c",       "arm/linux/chipset.c", "arm/linux/clusters.c",
            "arm/linux/cpuinfo.c",     "arm/linux/hwcap.c", "arm/linux/init.c",    "arm/linux/midr.c",
            "arm/linux/aarch64-isa.c",
        }) |file| {
            files.append(b.allocator, b.fmt(".vendor/cpuinfo/src/{s}", .{file})) catch @panic("oom");
        }
        if (target.result.abi.isAndroid()) {
            files.append(b.allocator, ".vendor/cpuinfo/src/arm/android/properties.c") catch @panic("oom");
        }
    }
    for (files.items) |file| {
        module.addCSourceFile(.{ .file = b.path(file), .flags = &flags });
    }
    const lib = b.addLibrary(.{ .name = "cpuinfo", .linkage = .static, .root_module = module });
    if (libc) |file| lib.setLibCFile(file);
    return lib;
}

fn buildPthreadpoolLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, libc: ?std.Build.LazyPath) *std.Build.Step.Compile {
    const module = b.createModule(.{ .target = target, .optimize = optimize });
    module.link_libc = true;
    if (needsPic(target)) module.pic = true;
    if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    module.addIncludePath(b.path(".vendor/pthreadpool/include"));
    module.addIncludePath(b.path(".vendor/pthreadpool/src"));
    module.addIncludePath(b.path(".vendor/fxdiv/include"));
    const flags = [_][]const u8{ "-std=gnu11", "-fno-sanitize=undefined", "-w", "-DPTHREADPOOL_USE_GCD=0", "-DPTHREADPOOL_USE_EVENT=0", "-DPTHREADPOOL_USE_FUTEX=0" };
    const sources: []const []const u8 = if (target.result.cpu.arch.isWasm())
        &.{ "legacy-api.c", "shim.c" }
    else
        &.{ "legacy-api.c", "portable-api.c", "memory.c", "pthreads.c" };
    for (sources) |file| {
        module.addCSourceFile(.{ .file = b.path(b.fmt(".vendor/pthreadpool/src/{s}", .{file})), .flags = &flags });
    }
    const lib = b.addLibrary(.{ .name = "pthreadpool", .linkage = .static, .root_module = module });
    if (libc) |file| lib.setLibCFile(file);
    return lib;
}

fn buildRuyLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, libc: ?std.Build.LazyPath) *std.Build.Step.Compile {
    const module = b.createModule(.{ .target = target, .optimize = optimize });
    module.link_libcpp = true;
    if (needsPic(target)) module.pic = true;
    if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    if (target.result.cpu.arch.isWasm()) module.addIncludePath(b.path("adapters/tracking/wasi_std"));
    module.addIncludePath(b.path(".vendor/ruy"));
    module.addIncludePath(b.path(".vendor/cpuinfo/include"));
    var ruy_flags: std.ArrayList([]const u8) = .empty;
    ruy_flags.appendSlice(b.allocator, &.{ "-std=c++17", "-fno-exceptions", "-fno-sanitize=undefined", "-w" }) catch @panic("oom");
    const flags = ruy_flags.items;
    var sources: std.ArrayList([]const u8) = .empty;
    listFilesRecursive(b, ".vendor/ruy/ruy", ".cc", &.{
        "_test", "test_", "benchmark", "example", "gtest", "pmu", "_lib.cc", "test.cc",
    }, &sources);
    std.mem.sort([]const u8, sources.items, {}, struct {
        fn lessThan(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lessThan);
    for (sources.items) |file| {
        module.addCSourceFile(.{ .file = b.path(file), .flags = flags });
    }
    const lib = b.addLibrary(.{ .name = "ruy", .linkage = .static, .root_module = module });
    if (libc) |file| lib.setLibCFile(file);
    return lib;
}

// The flatbuffers runtime pieces the schema code links against; the
// headers carry almost everything, this archive holds the rest.

// ANGLE's own EGL/GLES2-over-Metal backend, the fix for real iOS
// hardware where native EAGLContext creation fails outright. Scoped the
// way Tint was: libANGLE core, only the Metal renderer backend, the
// translator, libGLESv2, libEGL - compiled directly, no GN/Ninja.
fn buildAngleLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const angle_dir = ".vendor/angle";
    const module = b.createModule(.{ .target = target, .optimize = optimize });
    module.link_libc = true;
    module.link_libcpp = true;
    addAppleSdkPaths(b, module);

    for ([_][]const u8{
        angle_dir ++ "/include",
        angle_dir ++ "/src",
        angle_dir ++ "/src/common/base",
        angle_dir ++ "/src/common/third_party/xxhash",
        "adapters/angle",
    }) |dir| {
        module.addIncludePath(b.path(dir));
    }

    module.addCMacro("ANGLE_ENABLE_METAL", "1");
    module.addCMacro("ANGLE_ENABLE_ESSL", "1");
    module.addCMacro("ANGLE_ENABLE_GLSL", "1");
    module.addCMacro("GL_GLES_PROTOTYPES", "0");
    module.addCMacro("EGL_EGL_PROTOTYPES", "0");
    module.addCMacro("LIBANGLE_IMPLEMENTATION", "1");
    module.addCMacro("LIBGLESV2_IMPLEMENTATION", "1");
    module.addCMacro("LIBEGL_IMPLEMENTATION", "1");
    module.addCMacro("ANGLE_UTIL_EXPORT", "");
    module.addCMacro("ANGLE_CAPTURE_ENABLED", "0");

    const flags = [_][]const u8{ "-std=c++20", "-fno-exceptions", "-fno-sanitize=undefined", "-w", "-fno-objc-arc" };

    // Backends and features this scope has no use for: other GPU APIs
    // (D3D/Vulkan/WGPU/desktop-GL/null, plus the DXGI/SPIR-V/Vulkan
    // common code they alone pull in), OpenCL, the experimental Rust
    // translator, frame capture, and code for platforms that aren't us.
    const angle_excludes = [_][]const u8{
        "_unittest.cpp",      "_test.cpp",                        "_fuzzer.cpp",                "_unittest.mm",                "_test.mm",
        "/fuzz/",             "/tests/",                          "/renderer/d3d/",             "/renderer/vulkan/",           "/renderer/wgpu/",
        "/renderer/null/",    "/renderer/gl/",                    "/renderer/cl/",              "/dxgi_support_table",         "/dxgi_format_map_autogen",
        "/CL",                "/cl_",                             "_cl_",                       "validationCL",                "PackedCLEnums",
        "system_utils_linux", "system_utils_win",                 "/common/gl/",                "/common/serializer/",         "/common/vulkan/",
        "/common/spirv/",     "/compiler/translator/ir/",         "/compiler/translator/hlsl/", "/compiler/translator/spirv/", "/compiler/translator/wgsl/",
        "/libANGLE/capture/",
        // The real ASTC decoder needs an external codec this project
        // doesn't vendor; AstcDecompressorNoOp.cpp is ANGLE's own
        // fallback for exactly that, same as angle_has_astc_encoder=false.
        "/image_util/AstcDecompressor.cpp",
        // gpu_info_util's real per-platform source list (src/libGLESv2.gni)
        // for iOS is exactly SystemInfo.cpp + SystemInfo_apple.mm +
        // SystemInfo_ios.cpp - every other SystemInfo_*.{cpp,mm} here is
        // a different platform's file.
        "SystemInfo_android",         "SystemInfo_fuchsia",          "SystemInfo_libpci",
        "SystemInfo_linux",   "SystemInfo_macos",                 "SystemInfo_vulkan",          "SystemInfo_win",              "SystemInfo_x11",
    };

    var sources: std.ArrayList([]const u8) = .empty;
    for ([_][]const u8{
        angle_dir ++ "/src/common",
        angle_dir ++ "/src/libANGLE",
        angle_dir ++ "/src/libGLESv2",
        angle_dir ++ "/src/libEGL",
        angle_dir ++ "/src/compiler",
        angle_dir ++ "/src/image_util",
        angle_dir ++ "/src/gpu_info_util",
    }) |dir| {
        listFilesRecursive(b, dir, ".cpp", &angle_excludes, &sources);
        listFilesRecursive(b, dir, ".mm", &angle_excludes, &sources);
    }
    std.mem.sort([]const u8, sources.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b_: []const u8) bool {
            return std.mem.lessThan(u8, a, b_);
        }
    }.lessThan);

    for (sources.items) |file| {
        module.addCSourceFile(.{ .file = b.path(file), .flags = &flags });
    }
    module.addCSourceFile(.{ .file = b.path("adapters/angle/compression_utils_portable.cc"), .flags = &flags });
    // xxhash.h alone only declares the API; this is its implementation.
    // A plain C file, so it gets its own flags rather than -std=c++20.
    const xxhash_flags = [_][]const u8{ "-fno-sanitize=undefined", "-w" };
    module.addCSourceFile(.{
        .file = b.path(angle_dir ++ "/src/common/third_party/xxhash/xxhash.c"),
        .flags = &xxhash_flags,
    });
    // Core code calls into FrameCaptureShared unconditionally even with
    // capture disabled - ANGLE's own GN build hits the same real gap
    // and papers over it with exactly these two stub sources.
    for ([_][]const u8{
        angle_dir ++ "/src/libANGLE/capture/FrameCapture_mock.cpp",
        angle_dir ++ "/src/libANGLE/capture/serialize_mock.cpp",
    }) |file| {
        module.addCSourceFile(.{ .file = b.path(file), .flags = &flags });
    }

    module.linkSystemLibrary("z", .{});
    module.linkFramework("Metal", .{});
    module.linkFramework("QuartzCore", .{});
    module.linkFramework("Foundation", .{});
    module.linkFramework("IOSurface", .{});

    return b.addLibrary(.{ .name = "angle", .linkage = .static, .root_module = module });
}

// The beauty effects engine from its pinned tree: the core graph, the
// filter set, raw data source and sinks, compiled per platform against the
// system gl it targets. The bundled face detector never builds; landmarks
// come from the tracking pipeline. Its color converter dependency builds
// from the sources the sink actually reaches for.
fn buildGpupixelLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, libc: ?std.Build.LazyPath) *std.Build.Step.Compile {
    const module = b.createModule(.{ .target = target, .optimize = optimize });
    module.link_libc = true;
    module.link_libcpp = true;
    if (needsPic(target)) module.pic = true;
    if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    for ([_][]const u8{
        ".vendor/gpupixel/include",
        ".vendor/gpupixel/src",
        ".vendor/gpupixel/third_party/ghc",
        ".vendor/libyuv/include",
        ".vendor/gpupixel/third_party/stb/include",
    }) |dir| {
        module.addIncludePath(b.path(dir));
    }
    if (target.result.os.tag == .ios) {
        module.addIncludePath(b.path(".vendor/angle/include"));
    }
    const os = target.result.os.tag;
    const platform_define: []const u8 = switch (os) {
        .macos => "GPUPIXEL_MAC",
        .ios => "GPUPIXEL_IOS",
        else => if (target.result.abi.isAndroid()) "GPUPIXEL_ANDROID" else "GPUPIXEL_LINUX",
    };
    module.addCMacro(platform_define, "1");

    var flags: std.ArrayList([]const u8) = .empty;
    flags.appendSlice(b.allocator, &.{ "-std=c++17", "-fno-exceptions", "-fno-sanitize=undefined", "-w" }) catch @panic("oom");
    // The gl include header imports the apple ui frameworks, so every
    // translation unit on those targets is objective c++.
    if (os == .macos or os == .ios) {
        flags.appendSlice(b.allocator, &.{ "-std=gnu++17", "-fno-objc-arc" }) catch @panic("oom");
    }

    const sources = [_][]const u8{
        "core/gpupixel.cc",
        "core/gpupixel_context.cc",
        "core/gpupixel_program.cc",
        "core/gpupixel_framebuffer.cc",
        "core/gpupixel_framebuffer_factory.cc",
        "source/source.cc",
        "source/source_raw_data.cc",
        "source/source_image.cc",
        "sink/sink_raw_data.cc",
        "sink/sink_raw_data_yuv.cc",
        "sink/sink_render.cc",
        "sink/sink.cc",
        "utils/math_toolbox.cc",
        "utils/dispatch_queue.cc",
        "utils/util.cc",
        "filter/contrast_filter.cc",
        "filter/glass_sphere_filter.cc",
        "filter/brightness_filter.cc",
        "filter/ios_blur_filter.cc",
        "filter/hsb_filter.cc",
        "filter/sobel_edge_detection_filter.cc",
        "filter/sphere_refraction_filter.cc",
        "filter/directional_sobel_edge_detection_filter.cc",
        "filter/blusher_filter.cc",
        "filter/box_high_pass_filter.cc",
        "filter/luminance_range_filter.cc",
        "filter/box_blur_filter.cc",
        "filter/sketch_filter.cc",
        "filter/directional_non_maximum_suppression_filter.cc",
        "filter/toon_filter.cc",
        "filter/pixellation_filter.cc",
        "filter/beauty_face_unit_filter.cc",
        "filter/single_component_gaussian_blur_filter.cc",
        "filter/non_maximum_suppression_filter.cc",
        "filter/canny_edge_detection_filter.cc",
        "filter/filter.cc",
        "filter/bilateral_filter.cc",
        "filter/color_matrix_filter.cc",
        "filter/exposure_filter.cc",
        "filter/rgb_filter.cc",
        "filter/face_makeup_filter.cc",
        "filter/hue_filter.cc",
        "filter/nearby_sampling3x3_filter.cc",
        "filter/posterize_filter.cc",
        "filter/color_invert_filter.cc",
        "filter/single_component_gaussian_blur_mono_filter.cc",
        "filter/gaussian_blur_mono_filter.cc",
        "filter/convolution3x3_filter.cc",
        "filter/weak_pixel_inclusion_filter.cc",
        "filter/halftone_filter.cc",
        "filter/saturation_filter.cc",
        "filter/emboss_filter.cc",
        "filter/grayscale_filter.cc",
        "filter/lipstick_filter.cc",
        "filter/box_mono_blur_filter.cc",
        "filter/box_difference_filter.cc",
        "filter/crosshatch_filter.cc",
        "filter/filter_group.cc",
        "filter/gaussian_blur_filter.cc",
        "filter/beauty_face_filter.cc",
        "filter/face_reshape_filter.cc",
        "filter/white_balance_filter.cc",
        "filter/smooth_toon_filter.cc",
    };
    // The compiler picks the language from the extension, and these
    // sources import ui frameworks on the apple targets, so each compiles
    // through a generated objective c++ includer there.
    const apple = os == .macos or os == .ios;
    const wrappers = b.addWriteFiles();
    for (sources) |file| {
        if (apple) {
            const name = std.mem.trimEnd(u8, file[std.mem.lastIndexOfScalar(u8, file, '/').? + 1 ..], ".c");
            const real_path = b.fmt(".vendor/gpupixel/src/{s}", .{file});
            // The wrapper's own text never changes between builds, so a
            // vendor patch editing real_path's content alone leaves
            // zig's cache none the wiser. Forces the wrapper to change.
            const real_content = readFromRoot(b, real_path, .limited(1 << 20)) catch @panic("gpupixel source unreadable");
            const fingerprint = std.hash.Wyhash.hash(0, real_content);
            const wrapper = wrappers.add(
                b.fmt("{s}.mm", .{name}),
                b.fmt("// fingerprint: {x}\n#include \"{s}\"\n", .{ fingerprint, fromRoot(b, real_path) }),
            );
            module.addCSourceFile(.{ .file = wrapper, .flags = flags.items });
        } else {
            module.addCSourceFile(.{ .file = b.path(b.fmt(".vendor/gpupixel/src/{s}", .{file})), .flags = flags.items });
        }
    }
    if (target.result.abi.isAndroid()) {
        module.addCSourceFile(.{ .file = b.path(".vendor/gpupixel/src/sink/sink_surface.cc"), .flags = flags.items });
    }

    module.linkLibrary(buildLibyuvLib(b, target, optimize, libc));

    // The engine's c boundary compiles into the same archive.
    if (apple) {
        module.addCSourceFile(.{ .file = b.path("adapters/beauty/beauty_shim_apple.mm"), .flags = flags.items });
        module.addCSourceFile(.{ .file = b.path("adapters/beauty/interop_apple.mm"), .flags = flags.items });
        module.linkFramework("CoreVideo", .{});
        if (os == .macos) module.linkFramework("OpenGL", .{});
        // Real OpenGL ES is gone on current iOS hardware; ANGLE's
        // EGL/GLES-over-Metal backend stands in (see buildAngleLib).
        if (os == .ios) module.linkLibrary(buildAngleLib(b, target, optimize));
    } else {
        module.addCSourceFile(.{ .file = b.path("adapters/beauty/beauty_shim.cc"), .flags = flags.items });
        if (target.result.abi.isAndroid()) {
            module.addCSourceFile(.{ .file = b.path("adapters/beauty/interop_android.cc"), .flags = flags.items });
        }
    }

    const lib = b.addLibrary(.{ .name = "gpupixel", .linkage = .static, .root_module = module });
    if (libc) |file| lib.setLibCFile(file);
    return lib;
}

// The color converter the beauty engine's raw sinks call into, from the
// engine's own tree. Its row kernels carry inline assembly for the newer
// vector instructions with runtime dispatch deciding what executes, so the
// module compiles with those features available; the scalable extensions
// stay out entirely.
// Jolt compiles from source under the one build orchestration - the
// samples and their proprietary Assets/ never enter the build (see the
// decisions record). Single-threaded determinism is the harness's own
// job-system choice at runtime, not a compile flag.
// Jolt's compile flags, plus on the web tier a force-include of the
// single-thread std threading stubs ahead of its headers.
fn joltFlags(b: *std.Build, target: std.Build.ResolvedTarget) []const []const u8 {
    var flags: std.ArrayList([]const u8) = .empty;
    flags.appendSlice(b.allocator, &.{ "-std=c++17", "-fno-exceptions", "-fno-sanitize=undefined", "-w", "-DJPH_USE_CPU_COMPUTE" }) catch @panic("OOM");
    if (target.result.os.tag == .emscripten) {
        flags.append(b.allocator, "-include") catch @panic("OOM");
        flags.append(b.allocator, fromRoot(b, "adapters/physics/em_thread_stub.h")) catch @panic("OOM");
    }
    return flags.items;
}

fn buildJoltLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const module = b.createModule(.{ .target = target, .optimize = optimize });
    if (needsPic(target)) module.pic = true;
    module.link_libc = true;
    module.link_libcpp = true;
    module.addIncludePath(b.path(".vendor/jolt"));
    addCTargetSysroot(b, module, target);
    var sources: std.ArrayList([]const u8) = .empty;
    listFilesRecursive(b, ".vendor/jolt/Jolt", ".cpp", &.{}, &sources);
    std.mem.sort([]const u8, sources.items, {}, struct {
        fn lessThan(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lessThan);
    const flags = joltFlags(b, target);
    for (sources.items) |file| {
        module.addCSourceFile(.{ .file = b.path(file), .flags = flags });
    }
    return b.addLibrary(.{ .name = "jolt", .linkage = .static, .root_module = module });
}

fn buildLibyuvLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, libc: ?std.Build.LazyPath) *std.Build.Step.Compile {
    const root = ".vendor/libyuv";
    const yuv_target = if (target.result.cpu.arch == .aarch64) blk: {
        var query = target.query;
        query.cpu_model = .baseline;
        query.cpu_features_add = std.Target.aarch64.featureSet(&.{ .dotprod, .i8mm });
        break :blk b.resolveTargetQuery(query);
    } else target;
    const module = b.createModule(.{ .target = yuv_target, .optimize = optimize });
    if (needsPic(target)) module.pic = true;
    module.link_libc = true;
    module.link_libcpp = true;
    if (target.result.abi.isAndroid()) {
        // The pinned libyuv pulls libc headers gpupixel's older bundled
        // copy never did; like every other android C++ module, it needs
        // the NDK sysroot includes.
        if (ndkSysroot(b)) |sysroot| addNdkPaths(b, module, sysroot, androidTriple(target.result.cpu.arch));
    }
    if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    module.addIncludePath(b.path(b.fmt("{s}/include", .{root})));
    var yuv_sources: std.ArrayList([]const u8) = .empty;
    listFilesRecursive(b, b.fmt("{s}/source", .{root}), ".cc", &.{
        "_test", "_unittest", "mjpeg",
    }, &yuv_sources);
    std.mem.sort([]const u8, yuv_sources.items, {}, struct {
        fn lessThan(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lessThan);
    const yuv_flags = [_][]const u8{
        "-std=c++17",           "-fno-exceptions",      "-fno-sanitize=undefined", "-w",
        "-DLIBYUV_DISABLE_SVE", "-DLIBYUV_DISABLE_SME",
    };
    for (yuv_sources.items) |file| {
        module.addCSourceFile(.{ .file = b.path(file), .flags = &yuv_flags });
    }
    const lib = b.addLibrary(.{ .name = "yuv", .linkage = .static, .root_module = module });
    if (libc) |file| lib.setLibCFile(file);
    return lib;
}

/// Whether a vendored library's objects must be position independent. Android
/// has always needed it for its .so; so does any other ELF target whose
/// objects reach a shared library, which is what the server build links.
fn needsPic(target: std.Build.ResolvedTarget) bool {
    return target.result.abi.isAndroid() or target.result.os.tag == .linux;
}

/// flatbuffers reads _XOPEN_VERSION to decide it may call strtoull_l and its
/// siblings. musl defines that version and provides no such function, so every
/// module that compiles a flatbuffers header says which it has rather than
/// letting a feature macro guess.
fn addFlatbuffersLocale(module: *std.Build.Module, target: std.Build.ResolvedTarget) void {
    module.addCMacro("FLATBUFFERS_LOCALE_INDEPENDENT", if (target.result.abi.isMusl()) "0" else "1");
}

fn buildFlatbuffersLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, libc: ?std.Build.LazyPath) *std.Build.Step.Compile {
    const module = b.createModule(.{ .target = target, .optimize = optimize });
    module.link_libcpp = true;
    if (needsPic(target)) module.pic = true;
    if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    if (target.result.cpu.arch.isWasm()) module.addIncludePath(b.path("adapters/tracking/wasi_std"));
    module.addIncludePath(b.path(".vendor/flatbuffers/include"));
    module.addCSourceFile(.{
        .file = b.path(".vendor/flatbuffers/src/util.cpp"),
        .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-sanitize=undefined", "-w" },
    });
    addFlatbuffersLocale(module, target);
    const lib = b.addLibrary(.{ .name = "flatbuffers", .linkage = .static, .root_module = module });
    if (libc) |file| lib.setLibCFile(file);
    return lib;
}

fn buildFarmhashLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, libc: ?std.Build.LazyPath) *std.Build.Step.Compile {
    const module = b.createModule(.{ .target = target, .optimize = optimize });
    module.link_libcpp = true;
    if (needsPic(target)) module.pic = true;
    if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    module.addIncludePath(b.path(".vendor/farmhash/src"));
    module.addCSourceFile(.{
        .file = b.path(".vendor/farmhash/src/farmhash.cc"),
        .flags = &.{ "-std=c++17", "-fno-exceptions", "-fno-sanitize=undefined", "-w" },
    });
    const lib = b.addLibrary(.{ .name = "farmhash", .linkage = .static, .root_module = module });
    if (libc) |file| lib.setLibCFile(file);
    return lib;
}

// Reads one SET(<name> ...) source list out of a cmake file in a pinned
// tree. The generated microkernel lists are the runtime's own source of
// truth for what compiles on each processor; parsing them keeps this build
// aligned with the pin instead of a hand-copied snapshot that would rot.
fn cmakeSourceList(b: *std.Build, root: []const u8, cmake_path: []const u8, var_name: []const u8, out: *std.ArrayList([]const u8)) void {
    const text = readFromRoot(b, cmake_path, .limited(8 << 20)) catch |err|
        std.debug.panic("unreadable cmake list {s}: {s}", .{ cmake_path, @errorName(err) });
    const open = b.fmt("SET({s}", .{var_name});
    var search: usize = 0;
    const body_start = while (std.mem.indexOfPos(u8, text, search, open)) |at| {
        const after = at + open.len;
        if (after < text.len and std.ascii.isWhitespace(text[after])) break after;
        search = at + 1;
    } else std.debug.panic("{s} not found in {s}", .{ var_name, cmake_path });
    var tokens = std.mem.tokenizeAny(u8, text[body_start..], " \t\r\n");
    while (tokens.next()) |raw| {
        var token = raw;
        const closes = std.mem.endsWith(u8, token, ")");
        if (closes) token = token[0 .. token.len - 1];
        // Entries referencing cmake variables (the generated identifier
        // file) are produced by this build separately.
        if (token.len > 0 and std.mem.indexOfScalar(u8, token, '$') == null) {
            out.append(b.allocator, b.fmt("{s}/{s}", .{ root, token })) catch @panic("oom");
        }
        if (closes) return;
    }
    std.debug.panic("unterminated {s} in {s}", .{ var_name, cmake_path });
}

fn is_wasm_arch(target: std.Build.ResolvedTarget) bool {
    return target.result.cpu.arch.isWasm();
}

const XnnpackFamily = struct {
    list: []const u8,
    variable: []const u8,
    features: std.Target.Cpu.Feature.Set = std.Target.Cpu.Feature.Set.empty,
    exclude_contains: []const []const u8 = &.{},
};

// Production microkernel families per processor, each with the cpu features
// its sources require. Dispatch picks among them at runtime from detected
// features, so every family compiles into its own archive built for exactly
// that feature set; a family must never leak instructions into another.
const aarch64_feature = std.Target.aarch64.featureSet;
const xnnpack_aarch64_families = [_]XnnpackFamily{
    .{ .list = "scalar_microkernels.cmake", .variable = "PROD_SCALAR_MICROKERNEL_SRCS" },
    .{ .list = "neon_microkernels.cmake", .variable = "PROD_NEON_MICROKERNEL_SRCS" },
    .{ .list = "neonfp16_microkernels.cmake", .variable = "PROD_NEONFP16_MICROKERNEL_SRCS" },
    .{ .list = "neonfma_microkernels.cmake", .variable = "PROD_NEONFMA_MICROKERNEL_SRCS" },
    .{ .list = "neonv8_microkernels.cmake", .variable = "PROD_NEONV8_MICROKERNEL_SRCS" },
    .{ .list = "neon_aarch64_microkernels.cmake", .variable = "PROD_NEON_AARCH64_MICROKERNEL_SRCS" },
    .{ .list = "neonfma_aarch64_microkernels.cmake", .variable = "PROD_NEONFMA_AARCH64_MICROKERNEL_SRCS" },
    .{ .list = "fp16arith_microkernels.cmake", .variable = "PROD_FP16ARITH_MICROKERNEL_SRCS", .features = aarch64_feature(&.{.fullfp16}) },
    .{ .list = "neonfp16arith_microkernels.cmake", .variable = "PROD_NEONFP16ARITH_MICROKERNEL_SRCS", .features = aarch64_feature(&.{.fullfp16}) },
    .{ .list = "neonfp16arith_aarch64_microkernels.cmake", .variable = "PROD_NEONFP16ARITH_AARCH64_MICROKERNEL_SRCS", .features = aarch64_feature(&.{.fullfp16}) },
    .{ .list = "neondot_microkernels.cmake", .variable = "PROD_NEONDOT_MICROKERNEL_SRCS", .features = aarch64_feature(&.{.dotprod}) },
    .{ .list = "neondot_aarch64_microkernels.cmake", .variable = "PROD_NEONDOT_AARCH64_MICROKERNEL_SRCS", .features = aarch64_feature(&.{.dotprod}) },
    .{ .list = "neondotfp16arith_microkernels.cmake", .variable = "PROD_NEONDOTFP16ARITH_MICROKERNEL_SRCS", .features = aarch64_feature(&.{ .dotprod, .fullfp16 }) },
    .{ .list = "neoni8mm_microkernels.cmake", .variable = "PROD_NEONI8MM_MICROKERNEL_SRCS", .features = aarch64_feature(&.{ .i8mm, .fullfp16 }) },
    .{ .list = "aarch64_microkernels.cmake", .variable = "PROD_AARCH64_ASM_MICROKERNEL_SRCS", .features = aarch64_feature(&.{ .fullfp16, .dotprod }) },
};

const x86_feature = std.Target.x86.featureSet;
const x86_avx512_base = [_]std.Target.x86.Feature{ .f16c, .fma, .avx512f, .avx512cd, .avx512bw, .avx512dq, .avx512vl };
const xnnpack_x86_64_families = [_]XnnpackFamily{
    .{ .list = "scalar_microkernels.cmake", .variable = "PROD_SCALAR_MICROKERNEL_SRCS" },
    .{ .list = "sse_microkernels.cmake", .variable = "PROD_SSE_MICROKERNEL_SRCS" },
    .{ .list = "sse2_microkernels.cmake", .variable = "PROD_SSE2_MICROKERNEL_SRCS" },
    .{ .list = "sse2fma_microkernels.cmake", .variable = "PROD_SSE2FMA_MICROKERNEL_SRCS" },
    .{ .list = "ssse3_microkernels.cmake", .variable = "PROD_SSSE3_MICROKERNEL_SRCS", .features = x86_feature(&.{.ssse3}) },
    .{ .list = "sse41_microkernels.cmake", .variable = "PROD_SSE41_MICROKERNEL_SRCS", .features = x86_feature(&.{.sse4_1}) },
    .{ .list = "avx_microkernels.cmake", .variable = "PROD_AVX_MICROKERNEL_SRCS", .features = x86_feature(&.{.avx}) },
    .{ .list = "f16c_microkernels.cmake", .variable = "PROD_F16C_MICROKERNEL_SRCS", .features = x86_feature(&.{.f16c}) },
    .{ .list = "fma3_microkernels.cmake", .variable = "PROD_FMA3_MICROKERNEL_SRCS", .features = x86_feature(&.{ .f16c, .fma }) },
    .{ .list = "avx2_microkernels.cmake", .variable = "PROD_AVX2_MICROKERNEL_SRCS", .features = x86_feature(&.{ .f16c, .fma, .avx2 }) },
    .{ .list = "avx256skx_microkernels.cmake", .variable = "PROD_AVX256SKX_MICROKERNEL_SRCS", .features = x86_feature(&x86_avx512_base) },
    .{ .list = "avx256vnni_microkernels.cmake", .variable = "PROD_AVX256VNNI_MICROKERNEL_SRCS", .features = x86_feature(&(x86_avx512_base ++ [_]std.Target.x86.Feature{.avx512vnni})) },
    .{ .list = "avx512f_microkernels.cmake", .variable = "PROD_AVX512F_MICROKERNEL_SRCS", .features = x86_feature(&.{.avx512f}) },
    .{ .list = "avx512skx_microkernels.cmake", .variable = "PROD_AVX512SKX_MICROKERNEL_SRCS", .features = x86_feature(&x86_avx512_base) },
    .{ .list = "avx512vbmi_microkernels.cmake", .variable = "PROD_AVX512VBMI_MICROKERNEL_SRCS", .features = x86_feature(&(x86_avx512_base ++ [_]std.Target.x86.Feature{.avx512vbmi})) },
    .{ .list = "avx512vnni_microkernels.cmake", .variable = "PROD_AVX512VNNI_MICROKERNEL_SRCS", .features = x86_feature(&(x86_avx512_base ++ [_]std.Target.x86.Feature{.avx512vnni})) },
};

const wasm_feature = std.Target.wasm.featureSet;
const xnnpack_wasm_families = [_]XnnpackFamily{
    .{ .list = "scalar_microkernels.cmake", .variable = "PROD_SCALAR_MICROKERNEL_SRCS" },
    .{ .list = "wasmsimd_microkernels.cmake", .variable = "PROD_WASMSIMD_MICROKERNEL_SRCS", .features = wasm_feature(&.{.simd128}) },
    // The pure half precision math kernels use instructions browsers do
    // not validate yet; the ones converting to and from full precision
    // stay, and the config never selects the excluded ones while their
    // toggle is off.
    .{ .list = "wasmrelaxedsimd_microkernels.cmake", .variable = "PROD_WASMRELAXEDSIMD_MICROKERNEL_SRCS", .features = wasm_feature(&.{ .simd128, .relaxed_simd }), .exclude_contains = &.{"/gen/f16-v"} },
};

// The inference runtime's cpu backend as one static archive: the shared
// library groups from the runtime's build plus the production microkernels
// for the target processor. The build identifier the weight cache checks
// is derived from the vendor pin, so it changes exactly when the vendored
// revision does.
fn xnnpackConfigureModule(b: *std.Build, module: *std.Build.Module, target: std.Build.ResolvedTarget) void {
    module.link_libc = true;
    module.link_libcpp = true;
    if (target.result.cpu.arch.isWasm()) {
        module.addIncludePath(b.path("adapters/tracking/wasi_std"));
        // The web target maps memory through the engine, never a memory
        // mapping syscall.
        module.addCMacro("XNN_HAS_MMAP", "0");
    }
    if (needsPic(target)) module.pic = true;
    if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    for ([_][]const u8{
        ".vendor/xnnpack",             ".vendor/xnnpack/include", ".vendor/xnnpack/src",
        ".vendor/pthreadpool/include", ".vendor/fxdiv/include",   ".vendor/fp16/include",
        ".vendor/cpuinfo/include",
    }) |dir| {
        module.addIncludePath(b.path(dir));
    }
    const arch = target.result.cpu.arch;
    const is_arm = arch == .aarch64;
    const is_x86 = arch == .x86_64;
    const toggles = [_]struct { name: []const u8, on: bool }{
        .{ .name = "XNN_ENABLE_ARM_FP16_VECTOR", .on = is_arm },
        .{ .name = "XNN_ENABLE_ARM_FP16_SCALAR", .on = is_arm },
        .{ .name = "XNN_ENABLE_ARM_BF16", .on = false },
        .{ .name = "XNN_ENABLE_ARM_DOTPROD", .on = is_arm },
        .{ .name = "XNN_ENABLE_ARM_I8MM", .on = is_arm },
        .{ .name = "XNN_ENABLE_ARM_SME", .on = false },
        .{ .name = "XNN_ENABLE_ARM_SME2", .on = false },
        .{ .name = "XNN_ENABLE_RISCV_VECTOR", .on = false },
        .{ .name = "XNN_ENABLE_RISCV_FP16_VECTOR", .on = false },
        .{ .name = "XNN_ENABLE_SSE", .on = is_x86 },
        .{ .name = "XNN_ENABLE_SSE2", .on = is_x86 },
        .{ .name = "XNN_ENABLE_SSSE3", .on = is_x86 },
        .{ .name = "XNN_ENABLE_SSE41", .on = is_x86 },
        .{ .name = "XNN_ENABLE_AVX", .on = is_x86 },
        .{ .name = "XNN_ENABLE_F16C", .on = is_x86 },
        .{ .name = "XNN_ENABLE_FMA3", .on = is_x86 },
        .{ .name = "XNN_ENABLE_AVX2", .on = is_x86 },
        .{ .name = "XNN_ENABLE_AVXVNNI", .on = false },
        .{ .name = "XNN_ENABLE_AVXVNNIINT8", .on = false },
        .{ .name = "XNN_ENABLE_AVX256SKX", .on = is_x86 },
        .{ .name = "XNN_ENABLE_AVX256VNNI", .on = is_x86 },
        .{ .name = "XNN_ENABLE_AVX256VNNIGFNI", .on = false },
        .{ .name = "XNN_ENABLE_AVX512F", .on = is_x86 },
        .{ .name = "XNN_ENABLE_AVX512SKX", .on = is_x86 },
        .{ .name = "XNN_ENABLE_AVX512VBMI", .on = is_x86 },
        .{ .name = "XNN_ENABLE_AVX512VNNI", .on = is_x86 },
        .{ .name = "XNN_ENABLE_AVX512VNNIGFNI", .on = false },
        .{ .name = "XNN_ENABLE_AVX512AMX", .on = false },
        .{ .name = "XNN_ENABLE_AVX512FP16", .on = false },
        .{ .name = "XNN_ENABLE_AVX512BF16", .on = false },
        .{ .name = "XNN_ENABLE_WASMRELAXEDSIMDFP16", .on = false },
        .{ .name = "XNN_ENABLE_VSX", .on = false },
        .{ .name = "XNN_ENABLE_HVX", .on = false },
        .{ .name = "XNN_ENABLE_ASSEMBLY", .on = is_arm },
        .{ .name = "XNN_ENABLE_SPARSE", .on = true },
        .{ .name = "XNN_ENABLE_RNDNU16", .on = false },
        .{ .name = "XNN_ENABLE_KLEIDIAI", .on = false },
        .{ .name = "XNN_ENABLE_WASM_REVECTORIZE", .on = false },
        .{ .name = "XNN_ENABLE_CPUINFO", .on = !arch.isWasm() },
        .{ .name = "XNN_LOG_LEVEL", .on = false },
    };
    for (toggles) |toggle| {
        module.addCMacro(toggle.name, if (toggle.on) "1" else "0");
    }
    if (target.result.os.tag == .linux) module.addCMacro("_GNU_SOURCE", "1");
}

fn buildXnnpackLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, libc: ?std.Build.LazyPath, family_sink: ?*std.ArrayList(*std.Build.Step.Compile)) *std.Build.Step.Compile {
    const module = b.createModule(.{ .target = target, .optimize = optimize });
    xnnpackConfigureModule(b, module, target);
    const is_arm = target.result.cpu.arch == .aarch64;
    const is_x86 = target.result.cpu.arch == .x86_64;

    var shared: std.ArrayList([]const u8) = .empty;
    for ([_][]const u8{ "OPERATOR_SRCS", "REFERENCE_SRCS", "SUBGRAPH_SRCS", "LOGGING_SRCS", "XNNPACK_SRCS", "TABLE_SRCS" }) |group| {
        cmakeSourceList(b, ".vendor/xnnpack", ".vendor/xnnpack/CMakeLists.txt", group, &shared);
    }
    for ([_][]const u8{
        "src/sanitizers.c",                  "src/configs/hardware-config.c",   "src/xnnpack/init-once.c",
        "src/indirection.c",                 "src/microparams-init.c",          "src/normalization.c",
        "src/pack-lh.cc",                    "src/reference/packing.cc",        "src/allocator.c",
        "src/cache.c",                       "src/datatype.c",                  "src/operators/fingerprint_id.c",
        "src/operators/fingerprint_cache.c", "src/xnnpack/fingerprint_check.c", "src/memory.c",
        "src/microkernel-utils.c",           "src/mutex.c",                     "src/operator-run.c",
        "src/operator-utils.c",
    }) |file| {
        shared.append(b.allocator, b.fmt(".vendor/xnnpack/{s}", .{file})) catch @panic("oom");
    }
    const c_flags = [_][]const u8{ "-std=gnu99", "-fno-sanitize=undefined", "-w" };
    var xnn_cxx: std.ArrayList([]const u8) = .empty;
    xnn_cxx.appendSlice(b.allocator, &.{ "-std=c++17", "-fno-exceptions", "-fno-sanitize=undefined", "-w" }) catch @panic("oom");
    const cxx_flags = xnn_cxx.items;
    var seen = std.StringHashMap(void).init(b.allocator);
    for (shared.items) |file| {
        if ((seen.getOrPut(file) catch @panic("oom")).found_existing) continue;
        const flags: []const []const u8 = if (std.mem.endsWith(u8, file, ".cc")) cxx_flags else &c_flags;
        module.addCSourceFile(.{ .file = b.path(file), .flags = flags });
    }

    var micro_c_flags: std.ArrayList([]const u8) = .empty;
    micro_c_flags.appendSlice(b.allocator, &c_flags) catch @panic("oom");
    micro_c_flags.append(b.allocator, "-fno-math-errno") catch @panic("oom");
    if (is_x86) {
        micro_c_flags.appendSlice(b.allocator, &.{ "-mstack-alignment=64", "-fomit-frame-pointer", "-mstackrealign" }) catch @panic("oom");
    }
    const families: []const XnnpackFamily = if (is_arm)
        &xnnpack_aarch64_families
    else if (target.result.cpu.arch.isWasm())
        &xnnpack_wasm_families
    else
        &xnnpack_x86_64_families;
    for (families) |family| {
        const wants_features = !family.features.eql(std.Target.Cpu.Feature.Set.empty);
        const family_module = if (wants_features) blk: {
            var query = target.query;
            query.cpu_model = .baseline;
            query.cpu_features_add = family.features;
            const family_target = b.resolveTargetQuery(query);
            const family_module = b.createModule(.{ .target = family_target, .optimize = optimize });
            xnnpackConfigureModule(b, family_module, family_target);
            break :blk family_module;
        } else module;
        var sources: std.ArrayList([]const u8) = .empty;
        cmakeSourceList(b, ".vendor/xnnpack", b.fmt(".vendor/xnnpack/cmake/gen/{s}", .{family.list}), family.variable, &sources);
        var added = false;
        family_files: for (sources.items) |file| {
            if ((seen.getOrPut(file) catch @panic("oom")).found_existing) continue;
            for (family.exclude_contains) |pattern| {
                if (std.mem.indexOf(u8, file, pattern) != null) continue :family_files;
            }
            // Assembly runs through the integrated assembler, which takes
            // its instruction set from the architecture flag, not from the
            // module's cpu features.
            const flags: []const []const u8 = if (std.mem.endsWith(u8, file, ".cc"))
                cxx_flags
            else if (std.mem.endsWith(u8, file, ".S"))
                &[_][]const u8{ "-w", "-march=armv8.2-a+fp16+dotprod" }
            else
                micro_c_flags.items;
            family_module.addCSourceFile(.{ .file = b.path(file), .flags = flags });
            added = true;
        }
        if (wants_features and added) {
            const family_name = family.list[0 .. family.list.len - "_microkernels.cmake".len];
            const family_lib = b.addLibrary(.{
                .name = b.fmt("xnnpack-{s}", .{family_name}),
                .linkage = .static,
                .root_module = family_module,
            });
            if (libc) |file| family_lib.setLibCFile(file);
            if (family_sink) |sink| sink.append(b.allocator, family_lib) catch @panic("oom");
            module.linkLibrary(family_lib);
        }
    }

    const pin_text = readFromRoot(b, "third_party/xnnpack/pin.zon", .limited(4096)) catch @panic("xnnpack pin unreadable");
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(pin_text, &digest, .{});
    var id_source: std.ArrayList(u8) = .empty;
    id_source.appendSlice(b.allocator,
        \\#include <stdbool.h>
        \\#include <stdint.h>
        \\#include <stddef.h>
        \\#include <string.h>
        \\
        \\static const uint8_t xnn_build_identifier[] = {
        \\
    ) catch @panic("oom");
    for (digest, 0..) |byte, index| {
        id_source.appendSlice(b.allocator, b.fmt("{s}{d},", .{ if (index == 0) "  " else " ", byte })) catch @panic("oom");
    }
    id_source.appendSlice(b.allocator,
        \\
        \\};
        \\
        \\size_t xnn_experimental_get_build_identifier_size(void) {
        \\  return sizeof(xnn_build_identifier);
        \\}
        \\
        \\const void* xnn_experimental_get_build_identifier_data(void) {
        \\  return xnn_build_identifier;
        \\}
        \\
        \\bool xnn_experimental_check_build_identifier(const void* data, const size_t size) {
        \\  if (size != xnn_experimental_get_build_identifier_size()) {
        \\    return false;
        \\  }
        \\  return !memcmp(data, xnn_build_identifier, size);
        \\}
        \\
    ) catch @panic("oom");
    const identifier_file = b.addWriteFiles().add("xnnpack_build_identifier.c", id_source.items);
    module.addCSourceFile(.{ .file = identifier_file, .flags = &c_flags });

    const lib = b.addLibrary(.{ .name = "xnnpack", .linkage = .static, .root_module = module });
    if (libc) |file| lib.setLibCFile(file);
    return lib;
}

fn buildFft2dLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, libc: ?std.Build.LazyPath) *std.Build.Step.Compile {
    const module = b.createModule(.{ .target = target, .optimize = optimize });
    module.link_libc = true;
    if (needsPic(target)) module.pic = true;
    if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    const flags = [_][]const u8{ "-std=gnu99", "-fno-sanitize=undefined", "-w" };
    for ([_][]const u8{ "alloc.c", "fftsg.c", "fftsg2d.c" }) |file| {
        module.addCSourceFile(.{ .file = b.path(b.fmt(".vendor/fft2d/{s}", .{file})), .flags = &flags });
    }
    const lib = b.addLibrary(.{ .name = "fft2d", .linkage = .static, .root_module = module });
    if (libc) |file| lib.setLibCFile(file);
    return lib;
}

// One directory of runtime sources, mirroring the pinned build's shallow
// globs: every .c and .cc directly in the directory, minus test and tool
// files. Exclusions match on the file name.
const TfliteGroup = struct {
    dir: []const u8,
    exclude_contains: []const []const u8 = &.{},
    exclude_prefix: []const []const u8 = &.{},
};

const tflite_groups = [_]TfliteGroup{
    .{ .dir = ".", .exclude_contains = &.{ "tflite_with_xnnpack.", "with_selected_ops.", "tensorflow_profiler_logger.", "minimal_logging_" } },
    .{ .dir = "core" },
    .{ .dir = "core/acceleration/configuration", .exclude_contains = &.{"xnnpack_plugin"} },
    .{ .dir = "core/api" },
    .{ .dir = "core/async" },
    .{ .dir = "core/async/c" },
    .{ .dir = "core/async/interop" },
    .{ .dir = "core/async/interop/c" },
    .{ .dir = "core/c" },
    .{ .dir = "core/experimental/acceleration/configuration" },
    .{ .dir = "core/kernels" },
    .{ .dir = "core/tools" },
    .{ .dir = "c" },
    .{ .dir = "delegates" },
    .{ .dir = "delegates/external", .exclude_contains = &.{"_tester."} },
    .{ .dir = "delegates/xnnpack", .exclude_contains = &.{"_tester."} },
    .{ .dir = "experimental/remat" },
    .{ .dir = "experimental/resource" },
    .{ .dir = "kernels", .exclude_contains = &.{ "_test_util_internal.", "_ops_wrapper." }, .exclude_prefix = &.{"test_"} },
    .{ .dir = "kernels/internal" },
    .{ .dir = "kernels/internal/optimized" },
    .{ .dir = "kernels/internal/optimized/integer_ops" },
    .{ .dir = "kernels/internal/optimized/sparse_ops" },
    .{ .dir = "kernels/internal/optimized/4bit", .exclude_contains = &.{ "neon_", "sse_" } },
    .{ .dir = "kernels/internal/reference" },
    .{ .dir = "kernels/internal/reference/integer_ops" },
    .{ .dir = "kernels/internal/reference/sparse_ops" },
};

fn tfliteGroupSources(b: *std.Build, group: TfliteGroup, out: *std.ArrayList([]const u8)) void {
    const dir_path = if (std.mem.eql(u8, group.dir, "."))
        ".vendor/litert/tflite"
    else
        b.fmt(".vendor/litert/tflite/{s}", .{group.dir});
    // A directory absent from the pinned tree is an empty group, exactly
    // like the shallow glob it mirrors.
    var dir = openDirFromRoot(b, dir_path) orelse return;
    defer dir.close(b.graph.io);
    var it = dir.iterate();
    files: while (it.next(b.graph.io) catch null) |entry| {
        if (entry.kind != .file) continue;
        const name = entry.name;
        if (!std.mem.endsWith(u8, name, ".c") and !std.mem.endsWith(u8, name, ".cc")) continue;
        const stem = name[0..std.mem.lastIndexOfScalar(u8, name, '.').?];
        if (std.mem.endsWith(u8, stem, "_test") or std.mem.endsWith(u8, stem, "test_util")) continue;
        for (group.exclude_contains) |pattern| {
            if (std.mem.indexOf(u8, name, pattern) != null) continue :files;
        }
        for (group.exclude_prefix) |pattern| {
            if (std.mem.startsWith(u8, name, pattern)) continue :files;
        }
        out.append(b.allocator, b.fmt("{s}/{s}", .{ dir_path, name })) catch @panic("oom");
    }
}

// The inference runtime itself: interpreter, builtin kernels, and the cpu
// delegate, aggregated the same way the pinned build does. Graph rewriting
// pieces the runtime still reaches for live in the sibling tensorflow pin.
fn buildTfliteLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, flatc: *std.Build.Step.Compile, libc: ?std.Build.LazyPath, protoc: ?*std.Build.Step.Compile) *std.Build.Step.Compile {
    const module = b.createModule(.{ .target = target, .optimize = optimize });
    module.link_libc = true;
    module.link_libcpp = true;
    if (needsPic(target)) module.pic = true;
    if (target.result.os.tag == .ios) addAppleSdkPaths(b, module);
    // The single-thread standard thread surface: the wasi standard library
    // omits these headers, and this module runs on one thread by design.
    var wasm_compat_flags: []const []const u8 = &.{};
    if (target.result.cpu.arch.isWasm()) {
        module.addIncludePath(b.path("adapters/tracking/wasi_std"));
        module.addCMacro("TFLITE_MMAP_DISABLED", "1");
        module.addCMacro("_WASI_EMULATED_MMAN", "1");
        wasm_compat_flags = &.{ "-include", fromRoot(b, "adapters/tracking/wasi_std/wasi_compat.h") };
    }
    addFlatbuffersLocale(module, target);
    for ([_][]const u8{
        ".vendor/litert",              ".vendor/tensorflow", ".vendor/tensorflow/third_party/xla",
        ".vendor/flatbuffers/include", ".vendor/abseil",     ".vendor/eigen",
        ".vendor/ruy",                 ".vendor/gemmlowp",   ".vendor/ml-dtypes",
        ".vendor/farmhash/src",        ".vendor/neon2sse",   ".vendor/cpuinfo/include",
        ".vendor/pthreadpool/include", ".vendor/xnnpack",    ".vendor/xnnpack/include",
        ".vendor/fp16/include",
    }) |dir| {
        module.addIncludePath(b.path(dir));
    }

    // The cpu delegate checks its weight cache against a schema compiled at
    // build time by the pinned flatbuffers compiler.
    const schema_run = b.addRunArtifact(flatc);
    schema_run.addArgs(&.{ "-c", "--gen-mutable", "--gen-object-api", "-o" });
    const schema_out = schema_run.addOutputDirectoryArg("weight_cache_schema");
    schema_run.addFileArg(b.path(".vendor/litert/tflite/delegates/xnnpack/weight_cache_schema.fbs"));
    const generated = b.addWriteFiles();
    _ = generated.addCopyFile(schema_out.path(b, "weight_cache_schema_generated.h"), "tflite/delegates/xnnpack/weight_cache_schema_generated.h");
    module.addIncludePath(generated.getDirectory());

    module.addCMacro("EIGEN_NEON_GEBP_NR", "4");
    module.addCMacro("TFLITE_WITH_RUY", "1");
    module.addCMacro("TFLITE_KERNEL_USE_XNNPACK", "1");
    module.addCMacro("TFLITE_BUILD_WITH_XNNPACK_DELEGATE", "1");
    module.addCMacro("XNNPACK_DELEGATE_ENABLE_QS8", "1");
    module.addCMacro("XNNPACK_DELEGATE_ENABLE_QU8", "1");
    module.addCMacro("XNNPACK_DELEGATE_USE_LATEST_OPS", "1");
    module.addCMacro("XNNPACK_DELEGATE_ENABLE_SUBGRAPH_RESHAPING", "1");
    module.addCMacro("TFL_STATIC_LIBRARY_BUILD", "1");
    module.addCMacro("TF_MAJOR_VERSION", "2");
    module.addCMacro("TF_MINOR_VERSION", "19");
    module.addCMacro("TF_PATCH_VERSION", "0");
    module.addCMacro("TF_VERSION_SUFFIX", "\"\"");

    var sources: std.ArrayList([]const u8) = .empty;
    for (tflite_groups) |group| {
        tfliteGroupSources(b, group, &sources);
    }
    const os = target.result.os.tag;
    const logging_source: []const u8 = switch (os) {
        .ios => "minimal_logging_ios.cc",
        else => if (target.result.abi.isAndroid()) "minimal_logging_android.cc" else "minimal_logging_default.cc",
    };
    // Android asks for the neural networks delegate by name, so it is built
    // there; every other target keeps the delegate-free tflite, whose stubs
    // answer the same calls with "no delegate here".
    const android_nnapi = target.result.abi.isAndroid();
    if (android_nnapi) {
        for ([_][]const u8{
            "delegates/nnapi/nnapi_delegate.cc",
            "delegates/nnapi/nnapi_delegate_c_api.cc",
            "delegates/nnapi/quant_lstm_sup.cc",
            "nnapi/nnapi_implementation.cc",
            "nnapi/nnapi_util.cc",
        }) |file| {
            sources.append(b.allocator, b.fmt(".vendor/litert/tflite/{s}", .{file})) catch @panic("oom");
        }
    }
    for ([_][]const u8{
        "delegates/nnapi/nnapi_delegate_disabled.cc",
        "nnapi/nnapi_implementation_disabled.cc",
        "profiling/platform_profiler.cc",
        "profiling/root_profiler.cc",
        "profiling/telemetry/profiler.cc",
        "profiling/telemetry/telemetry.cc",
        "profiling/telemetry/c/telemetry_setting_internal.cc",
        "kernels/internal/utils/sparsity_format_converter.cc",
    }) |file| {
        if (android_nnapi and (std.mem.indexOf(u8, file, "nnapi") != null)) continue;
        sources.append(b.allocator, b.fmt(".vendor/litert/tflite/{s}", .{file})) catch @panic("oom");
    }
    sources.append(b.allocator, b.fmt(".vendor/litert/tflite/{s}", .{logging_source})) catch @panic("oom");
    // Apple's Neural Engine, through tflite's own CoreML delegate. The runtime already asks for
    // it by name on iOS, so leaving it out of the build left the call unresolvable: an unbuilt
    // capability, not a limitation. Objective-C++ against the platform frameworks, so it joins
    // only the Apple slices; every other target keeps the delegate-free tflite it had.
    if (os == .ios) {
        // Objective-C++, so no ARC (tflite manages its own retains) and no
        // objc exceptions either: leaving those on defines __EXCEPTIONS, and
        // eigen then compiles the try/throw path the rest of this archive is
        // built without.
        for ([_][]const u8{
            "delegates/coreml/coreml_delegate.mm",
            "delegates/coreml/coreml_delegate_kernel.mm",
            "delegates/coreml/coreml_executor.mm",
        }) |file| {
            module.addCSourceFile(.{
                .file = b.path(b.fmt(".vendor/litert/tflite/{s}", .{file})),
                .flags = &.{
                    "-std=c++20", "-fno-exceptions", "-fno-sanitize=undefined",
                    "-w",         "-fno-objc-arc",   "-fno-objc-exceptions",
                },
            });
        }
        listFilesRecursive(b, ".vendor/litert/tflite/delegates/coreml/builders", ".cc", &.{"_test.cc"}, &sources);
        // The delegate hands CoreML a serialized model spec, so coremltools'
        // .proto files and the protobuf runtime they generate against are
        // part of this archive. Both are lite-runtime, and nothing outside
        // the delegate references them.
        const spec_flags = [_][]const u8{ "-std=c++17", "-fno-exceptions", "-fno-sanitize=undefined", "-w" };
        var generated_sources: std.ArrayList([]const u8) = .empty;
        const spec_dir = coremlSpecSources(b, protoc.?, &generated_sources);
        module.addIncludePath(spec_dir);
        module.addIncludePath(b.path(".vendor/protobuf/src"));
        module.addIncludePath(b.path(".vendor/protobuf/third_party/utf8_range"));
        module.addCSourceFiles(.{ .root = spec_dir, .files = generated_sources.items, .flags = &spec_flags });
        var runtime_sources: std.ArrayList([]const u8) = .empty;
        protobufSources(b, &runtime_sources, false);
        addUtf8Range(b, module);
        for (runtime_sources.items) |file| {
            module.addCSourceFile(.{ .file = b.path(file), .flags = &spec_flags });
        }
    }
    if (target.result.abi.isAndroid()) {
        sources.append(b.allocator, ".vendor/litert/tflite/profiling/atrace_profiler.cc") catch @panic("oom");
    }
    for ([_][]const u8{
        "compiler/mlir/lite/allocation.cc",
        "compiler/mlir/lite/core/api/error_reporter.cc",
        "compiler/mlir/lite/core/api/flatbuffer_conversions.cc",
        "compiler/mlir/lite/core/model_builder_base.cc",
        "compiler/mlir/lite/experimental/remat/metadata_util.cc",
        if (target.result.cpu.arch.isWasm()) "compiler/mlir/lite/mmap_allocation_disabled.cc" else "compiler/mlir/lite/mmap_allocation.cc",
        "compiler/mlir/lite/schema/schema_utils.cc",
        "compiler/mlir/lite/utils/string_utils.cc",
    }) |file| {
        sources.append(b.allocator, b.fmt(".vendor/tensorflow/tensorflow/{s}", .{file})) catch @panic("oom");
    }
    std.mem.sort([]const u8, sources.items, {}, struct {
        fn lessThan(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lessThan);
    const c_flags = [_][]const u8{ "-std=gnu99", "-fno-sanitize=undefined", "-w" };
    var cxx_flags: std.ArrayList([]const u8) = .empty;
    cxx_flags.appendSlice(b.allocator, &.{ "-std=c++20", "-fno-exceptions", "-fno-sanitize=undefined", "-w" }) catch @panic("oom");
    cxx_flags.appendSlice(b.allocator, wasm_compat_flags) catch @panic("oom");
    if (target.result.cpu.arch == .x86_64) {
        cxx_flags.appendSlice(b.allocator, &.{ "-include", fromRoot(b, "adapters/tracking/x86_intrin.h") }) catch @panic("oom");
    }
    for (sources.items) |file| {
        const flags: []const []const u8 = if (std.mem.endsWith(u8, file, ".c")) &c_flags else cxx_flags.items;
        module.addCSourceFile(.{ .file = b.path(file), .flags = flags });
    }
    if (os == .ios) {
        module.addCSourceFile(.{
            .file = b.path(".vendor/litert/tflite/profiling/signpost_profiler.mm"),
            .flags = &.{ "-std=c++20", "-fno-exceptions", "-fno-sanitize=undefined", "-w", "-fno-objc-arc" },
        });
    }
    const lib = b.addLibrary(.{ .name = "tflite", .linkage = .static, .root_module = module });
    if (libc) |file| lib.setLibCFile(file);
    return lib;
}

fn addFlatcTool(b: *std.Build) ?*std.Build.Step.Compile {
    if (!vendorHas(b, &.{".vendor/flatbuffers/src/flatc_main.cpp"})) return null;
    const target = b.graph.host;
    const module = b.createModule(.{ .target = target, .optimize = .fast });
    module.link_libcpp = true;
    module.addIncludePath(b.path(".vendor/flatbuffers/include"));
    module.addIncludePath(b.path(".vendor/flatbuffers"));
    module.addIncludePath(b.path(".vendor/flatbuffers/grpc"));
    const flags = [_][]const u8{ "-std=c++17", "-fno-exceptions", "-fno-sanitize=undefined", "-w" };
    const sources = [_][]const u8{
        "src/idl_parser.cpp",                    "src/idl_gen_text.cpp",                "src/reflection.cpp",
        "src/util.cpp",                          "src/idl_gen_binary.cpp",              "src/idl_gen_cpp.cpp",
        "src/idl_gen_csharp.cpp",                "src/idl_gen_dart.cpp",                "src/idl_gen_kotlin.cpp",
        "src/idl_gen_kotlin_kmp.cpp",            "src/idl_gen_go.cpp",                  "src/idl_gen_java.cpp",
        "src/idl_gen_ts.cpp",                    "src/idl_gen_php.cpp",                 "src/idl_gen_python.cpp",
        "src/idl_gen_lobster.cpp",               "src/idl_gen_rust.cpp",                "src/idl_gen_fbs.cpp",
        "src/idl_gen_grpc.cpp",                  "src/idl_gen_json_schema.cpp",         "src/idl_gen_swift.cpp",
        "src/file_name_saving_file_manager.cpp", "src/file_binary_writer.cpp",          "src/file_writer.cpp",
        "src/flatc.cpp",                         "src/flatc_main.cpp",                  "src/binary_annotator.cpp",
        "src/annotated_binary_text_gen.cpp",     "src/bfbs_gen_lua.cpp",                "src/bfbs_gen_nim.cpp",
        "src/code_generators.cpp",               "include/codegen/python.cc",           "grpc/src/compiler/cpp_generator.cc",
        "grpc/src/compiler/go_generator.cc",     "grpc/src/compiler/java_generator.cc", "grpc/src/compiler/python_generator.cc",
        "grpc/src/compiler/swift_generator.cc",  "grpc/src/compiler/ts_generator.cc",
    };
    for (sources) |file| {
        module.addCSourceFile(.{ .file = b.path(b.fmt(".vendor/flatbuffers/{s}", .{file})), .flags = &flags });
    }
    const exe = b.addExecutable(.{ .name = "flatc", .root_module = module });
    const step = b.step("flatc", "Build the schema compiler from the pinned flatbuffers tree");
    step.dependOn(&b.addInstallArtifact(exe, .{}).step);
    return exe;
}

// Protobuf's own sources, minus its tests and its language backends' tests.
// The runtime half links into whatever needs the generated spec; the
// compiler half is host-only and exists to run protoc during the build.
fn protobufSources(b: *std.Build, out: *std.ArrayList([]const u8), with_compiler: bool) void {
    const excludes = [_][]const u8{
        "_test.cc", "test_util",   "unittest",    "_benchmark",    "mock_",
        "_mock.cc", "/testing/",   "fake_plugin", "tester.cc",     "main.cc",
        "/kotlin/", "test_plugin", "/cpp/tools/", "no_generators",
    };
    listFilesRecursive(b, ".vendor/protobuf/src/google/protobuf", ".cc", &excludes, out);
    var kept: std.ArrayList([]const u8) = .empty;
    for (out.items) |file| {
        const is_compiler = std.mem.indexOf(u8, file, "/compiler/") != null;
        if (is_compiler and !with_compiler) continue;
        kept.append(b.allocator, file) catch @panic("oom");
    }
    out.* = kept;
}

/// utf8_range is the one C file in the pin, so it carries its own flags
/// rather than the C++ standard every other protobuf source is built with.
fn addUtf8Range(b: *std.Build, module: *std.Build.Module) void {
    module.addCSourceFile(.{
        .file = b.path(".vendor/protobuf/third_party/utf8_range/utf8_range.c"),
        .flags = &.{ "-std=c11", "-fno-sanitize=undefined", "-w" },
    });
}

fn addProtocTool(b: *std.Build) ?*std.Build.Step.Compile {
    if (!vendorHas(b, &.{".vendor/protobuf/src/google/protobuf/message.cc"})) return null;
    const module = b.createModule(.{ .target = b.graph.host, .optimize = .fast });
    module.link_libcpp = true;
    module.addIncludePath(b.path(".vendor/protobuf/src"));
    module.addIncludePath(b.path(".vendor/protobuf/third_party/utf8_range"));
    module.addIncludePath(b.path(".vendor/abseil"));
    module.linkLibrary(buildAbseilLib(b, b.graph.host, .fast, null));
    var sources: std.ArrayList([]const u8) = .empty;
    protobufSources(b, &sources, true);
    sources.append(b.allocator, "tools/protoc_cpp_main.cc") catch @panic("oom");
    addUtf8Range(b, module);
    const flags = [_][]const u8{ "-std=c++17", "-fno-exceptions", "-fno-sanitize=undefined", "-w" };
    for (sources.items) |file| {
        module.addCSourceFile(.{ .file = b.path(file), .flags = &flags });
    }
    return b.addExecutable(.{ .name = "protoc", .root_module = module });
}

// Runs protoc over coremltools' model spec. Returns the directory the
// generated C++ landed in; the .pb.cc names mirror the .proto names, so the
// caller derives its source list from the pinned tree it just compiled.
fn coremlSpecSources(b: *std.Build, protoc: *std.Build.Step.Compile, out: *std.ArrayList([]const u8)) std.Build.LazyPath {
    const dir = ".vendor/coremltools/mlmodel/format";
    const run = b.addRunArtifact(protoc);
    run.addPrefixedDirectoryArg("--proto_path=", b.path(dir));
    const generated = run.addPrefixedOutputDirectoryArg("--cpp_out=", "coreml-spec");
    var protos: std.ArrayList([]const u8) = .empty;
    listFilesRecursive(b, dir, ".proto", &.{}, &protos);
    std.mem.sort([]const u8, protos.items, {}, struct {
        fn lessThan(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lessThan);
    // The specs import one another by bare name, so protoc has to run with
    // the format directory itself as the root; the delegate includes them
    // under mlmodel/format, so the output is staged back under that path.
    for (protos.items) |path| {
        const name = path[dir.len + 1 ..];
        run.addArg(name);
        const stem = name[0 .. name.len - ".proto".len];
        out.append(b.allocator, b.fmt("mlmodel/format/{s}.pb.cc", .{stem})) catch @panic("oom");
    }
    const staged = b.addWriteFiles();
    _ = staged.addCopyDirectory(generated, "mlmodel/format", .{});
    return staged.getDirectory();
}

/// The active iOS SDK path (iPhoneOS for device, iPhoneSimulator for the
/// simulator variant), taken from whichever of the two ios-*-sdk options
/// the currently-running addIosStepImpl call set, so it reaches exactly
/// the apple-target modules that call built while it was set - a graph-
/// wide sysroot would leak into the host tools compiled along the way.
/// Safe as a single mutable global because the build script runs the
/// device and simulator phases sequentially, never interleaved: each
/// phase's own modules read this only during their own synchronous
/// construction.
var apple_sdk: ?[]const u8 = null;
/// The native-heap lane's step, declared with the other steps and filled in
/// where the real inference modules are in scope.
var leak_scenario_step: *std.Build.Step = undefined;

fn addAppleSdkPaths(b: *std.Build, module: *std.Build.Module) void {
    const sdk = apple_sdk orelse return;
    module.addSystemIncludePath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "usr", "include" }) });
    module.addLibraryPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "usr", "lib" }) });
    module.addSystemFrameworkPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "System", "Library", "Frameworks" }) });
    // Newer sdks split pieces of the ui frameworks into sub frameworks.
    module.addSystemFrameworkPath(.{ .cwd_relative = b.pathJoin(&.{ sdk, "System", "Library", "SubFrameworks" }) });
}

const asan_runtime_name = "libclang_rt.asan_osx_dynamic.dylib";

/// Typechecks the Swift SDK against the simulator sdk, no linking and no vendor
/// archives. Null where Xcode is absent, so a linux runner skips it rather than
/// failing on a toolchain it was never going to have.
fn swiftTypecheckCommand(b: *std.Build) ?*std.Build.Step.Run {
    if (@import("builtin").os.tag != .macos) return null;
    // runAllowFail writes the code only when the child fails, so an
    // uninitialised one reads as a refusal and silently drops the lane.
    var code: u8 = 0;
    const sdk_out = b.runAllowFail(&.{ "xcrun", "--sdk", "iphonesimulator", "--show-sdk-path" }, &code, .ignore) catch return null;
    const sdk = std.mem.trim(u8, sdk_out, " \r\n\t");
    if (sdk.len == 0) return null;
    // The sdk path resolving is not the compiler being runnable: a nix shell can
    // answer the first and not have swiftc on its path, and a gate that reds for
    // that is the false gate this project keeps removing.
    var swift_code: u8 = 0;
    _ = b.runAllowFail(&.{ "xcrun", "swiftc", "--version" }, &swift_code, .ignore) catch return null;
    if (swift_code != 0) return null;
    const cmd = b.addSystemCommand(&.{
        "/bin/sh",                                                                                                                                                                                                     "-c",
        b.fmt("xcrun swiftc -typecheck -swift-version 6 -sdk {s} -target arm64-apple-ios17.0-simulator -I sdk/swift/Sources/CGosslens/include sdk/swift/Sources/Gosslens/*.swift sdk/swift/Examples/*.swift", .{sdk}),
    });
    cmd.setCwd(b.path("."));
    cmd.setName("swiftc -typecheck (sdk/swift)");
    return cmd;
}

/// Compiles the Kotlin SDK on the jvm. Null without the wrapper or without an
/// Android SDK: the library is an android-library, so gradle cannot resolve its
/// plugin there, and a gate that fails for a missing toolchain rather than a
/// missing symbol is the false gate this wave spent its time removing.
/// The TypeScript SDK typechecks. It was the one SDK sdk-check did not run a
/// compiler over, and an undeclared constant slipped through on exactly that.
fn typescriptTypecheckCommand(b: *std.Build) ?*std.Build.Step.Run {
    var code: u8 = 0;
    _ = b.runAllowFail(&.{ "/bin/sh", "-c", "command -v bun >/dev/null && test -f sdk/ts/tsconfig.json" }, &code, .ignore) catch return null;
    if (code != 0) return null;
    // The type packages have to be present for the check to mean anything: a
    // bare `bun x tsc` fetches the compiler and nothing the project declares,
    // so on a clean checkout it failed on the bun types and passed only where
    // somebody had installed by hand.
    const cmd = b.addSystemCommand(&.{ "/bin/sh", "-c", "bun install --frozen-lockfile && bun x tsc --noEmit" });
    cmd.setCwd(b.path("sdk/ts"));
    cmd.setName("tsc --noEmit (sdk/ts)");
    return cmd;
}

/// The C SDK's example, compiled against the staged header and run. It was the one
/// SDK surface no step exercised. The staging is a dependency in the graph rather
/// than a nested `zig build`.
fn cDemoCommand(b: *std.Build, c_step: *std.Build.Step) *std.Build.Step.Run {
    const cmd = b.addSystemCommand(&.{ "/bin/sh", "sdk/c/demo/build.sh" });
    cmd.setCwd(b.path("."));
    cmd.setName("c sdk example");
    cmd.setEnvironmentVariable("GOSS_C_STAGED", "1");
    cmd.step.dependOn(c_step);
    return cmd;
}

fn kotlinCompileCommand(b: *std.Build) ?*std.Build.Step.Run {
    var code: u8 = 0;
    _ = b.runAllowFail(&.{
        "/bin/sh", "-c",
        // The wrapper, an android sdk, and a gradle distribution already on the
        // machine. Without the last one the first run downloads gradle inside the
        // gate suite, which turns a source check into a network check.
        "test -x sdk/kotlin/gradlew" ++
            " && { test -n \"$ANDROID_HOME\" || test -n \"$ANDROID_SDK_ROOT\" || test -d \"$HOME/Library/Android/sdk\"; }" ++
            " && test -d \"$HOME/.gradle/wrapper/dists\"",
    }, &code, .ignore) catch return null;
    if (code != 0) return null;
    // The compile only. Style is the pinned ktlint cli's job, which reads the
    // sources the gradle plugin could not see.
    const cmd = b.addSystemCommand(&.{ "./gradlew", "--quiet", "compileDebugKotlin" });
    cmd.setCwd(b.path("sdk/kotlin"));
    cmd.setName("gradlew compileDebugKotlin (sdk/kotlin)");
    return cmd;
}

/// Where the platform sanitizer runtime lives. xcrun knows where clang is and
/// the runtime sits beside it; a toolchain may carry several version
/// directories for one clang, so take whichever actually holds the dylib.
fn detectAsanRuntimeDir(b: *std.Build) ?[]const u8 {
    if (@import("builtin").os.tag != .macos) return null;
    var code: u8 = 0;
    const clang_out = b.runAllowFail(&.{ "xcrun", "--find", "clang" }, &code, .ignore) catch return null;
    const clang = std.mem.trim(u8, clang_out, " \r\n\t");
    if (clang.len == 0) return null;
    const bin = std.fs.path.dirname(clang) orelse return null;
    const usr = std.fs.path.dirname(bin) orelse return null;
    const clang_root = b.pathJoin(&.{ usr, "lib", "clang" });
    var find_code: u8 = 0;
    const found = b.runAllowFail(&.{
        "/bin/sh",                                                                                     "-c",
        b.fmt("ls -d {s}/*/lib/darwin/{s} 2>/dev/null | head -1", .{ clang_root, asan_runtime_name }),
    }, &find_code, .ignore) catch return null;
    const dylib = std.mem.trim(u8, found, " \r\n\t");
    if (dylib.len == 0) return null;
    return b.dupe(std.fs.path.dirname(dylib) orelse return null);
}

/// Makes a binary load the platform sanitizer runtime at launch. See
/// harness/asan_stub.c for why this goes through a stub rather than linking the
/// runtime directly.
fn linkAsanThroughStub(b: *std.Build, exe: *std.Build.Step.Compile, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, runtime_dir: []const u8) void {
    const stub_module = b.createModule(.{ .target = target, .optimize = optimize });
    stub_module.link_libc = true;
    stub_module.addCSourceFile(.{
        .file = b.path("harness/asan_stub.c"),
        .flags = &.{ "-std=c99", "-fno-sanitize=undefined" },
    });
    const stub = b.addLibrary(.{
        .name = "clang_rt.asan_osx_dynamic",
        .linkage = .dynamic,
        .root_module = stub_module,
    });
    // The stub answers to the real runtime's own install name, so dyld loads
    // the real file through the rpath below rather than this placeholder.
    stub.install_name = b.fmt("@rpath/{s}", .{asan_runtime_name});
    exe.root_module.linkLibrary(stub);
    exe.root_module.addRPath(.{ .cwd_relative = runtime_dir });
    exe.root_module.addCSourceFile(.{
        .file = b.path("harness/asan_preload.c"),
        .flags = &.{ "-std=c99", "-fno-sanitize=undefined" },
    });
}

/// Every vendored archive a host binary needs to run real inference, beauty and
/// the image loader. Two binaries need exactly this set, the tracking harness
/// and the native-heap lane's scenario, so it is written once.
/// The system libraries and frameworks the engine's own objects need, for a
/// consumer that links the archive rather than the shared object. A shared
/// object records these for itself; an archive cannot.
fn addEngineSystemLibs(b: *std.Build, module: *std.Build.Module, target: std.Build.ResolvedTarget) void {
    _ = b;
    if (target.result.os.tag.isDarwin()) {
        for ([_][]const u8{ "AVFoundation", "CoreMedia", "CoreVideo", "Metal", "Foundation", "CoreGraphics", "ImageIO", "AppKit", "OpenGL" }) |name| {
            module.linkFramework(name, .{});
        }
        if (target.result.os.tag == .macos) module.linkFramework("ScreenCaptureKit", .{});
    }
}

/// Every archive the given library links, folded into one. A consumer linking
/// fully static has no way to discover the vendored archives behind a shared
/// object, and ordering a dozen of them by hand is a trap, so the staged
/// archive carries all of their objects directly.
fn foldArchives(b: *std.Build, lib: *std.Build.Step.Compile) std.Build.LazyPath {
    // qcL appends an input archive's members rather than nesting the archive,
    // which is the difference between a flat archive a linker reads and one it
    // ignores.
    const merge = b.addSystemCommand(&.{ b.graph.zig_exe, "ar", "qcL" });
    const out = merge.addOutputFileArg("libgosslens.a");
    merge.addArtifactArg(lib);
    // A vendored library links sub-archives of its own, one per instruction
    // set in the inference kernels, so collecting one level deep leaves a
    // linker short of exactly the kernels a device would pick.
    var seen: std.AutoHashMapUnmanaged(*std.Build.Step.Compile, void) = .empty;
    var paths: std.StringHashMapUnmanaged(void) = .empty;
    var queue: std.ArrayList(*std.Build.Step.Compile) = .empty;
    queue.append(b.allocator, lib) catch @panic("OOM");
    var at: usize = 0;
    while (at < queue.items.len) : (at += 1) {
        for (queue.items[at].root_module.getGraph().modules) |mod| {
            for (mod.link_objects.items) |obj| switch (obj) {
                .other_step => |step| {
                    if (step.kind != .lib or step.isDynamicLibrary()) continue;
                    if (seen.contains(step)) continue;
                    seen.put(b.allocator, step, {}) catch @panic("OOM");
                    merge.addArtifactArg(step);
                    queue.append(b.allocator, step) catch @panic("OOM");
                },
                .static_path => |path| {
                    const name = path.getDisplayName();
                    if (!std.mem.endsWith(u8, name, ".a")) continue;
                    if (paths.contains(name)) continue;
                    paths.put(b.allocator, name, {}) catch @panic("OOM");
                    merge.addFileArg(path);
                },
                else => {},
            };
        }
    }
    return out;
}

/// Links a vendored library and, for anything but a debug build, drops its
/// debug tables. Each builder returns a fresh compile, so this touches only
/// the instance this module links rather than a module shared with the tests.
fn linkStripped(module: *std.Build.Module, lib: *std.Build.Step.Compile, optimize: std.builtin.OptimizeMode) void {
    if (optimize != .debug) lib.root_module.strip = true;
    module.linkLibrary(lib);
}

fn addHostInferenceLibs(b: *std.Build, module: *std.Build.Module, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, flatc: *std.Build.Step.Compile) void {
    if (target.result.os.tag == .macos) {
        linkStripped(module, buildGpupixelLib(b, target, optimize, null), optimize);
        module.linkFramework("AppKit", .{});
        module.linkFramework("OpenGL", .{});
        module.linkFramework("CoreVideo", .{});
    } else {
        // The beauty archive carries the image loader implementation where it
        // links; elsewhere the binary compiles its own.
        module.addCSourceFile(.{
            .file = b.path("harness/stb_image_impl.c"),
            .flags = &.{ "-std=c99", "-fno-sanitize=undefined", "-w" },
        });
    }
    linkStripped(module, buildTfliteLib(b, target, optimize, flatc, null, null), optimize);
    linkStripped(module, buildXnnpackLib(b, target, optimize, null, null), optimize);
    linkStripped(module, buildAbseilLib(b, target, optimize, null), optimize);
    linkStripped(module, buildRuyLib(b, target, optimize, null), optimize);
    linkStripped(module, buildFarmhashLib(b, target, optimize, null), optimize);
    linkStripped(module, buildFlatbuffersLib(b, target, optimize, null), optimize);
    linkStripped(module, buildFft2dLib(b, target, optimize, null), optimize);
    linkStripped(module, buildCpuinfoLib(b, target, optimize, null), optimize);
    linkStripped(module, buildPthreadpoolLib(b, target, optimize, null), optimize);
    // The image loader implementation arrives inside the beauty archive; the
    // binary only includes the declarations.
    module.addIncludePath(b.path(".vendor/gpupixel/third_party/stb/include/stb"));
    attachC(b, module, "stb", "harness/stb_c.h");
}

fn buildBgfxLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    return buildBgfxLibFlags(b, target, optimize, &.{});
}

fn buildBgfxLibFlags(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, extra_flags: []const []const u8) *std.Build.Step.Compile {
    const debug_flag = if (optimize == .debug) "-DBX_CONFIG_DEBUG=1" else "-DBX_CONFIG_DEBUG=0";

    const bgfx_module = b.createModule(.{ .target = target, .optimize = optimize });
    bgfx_module.link_libc = true;
    bgfx_module.link_libcpp = true;
    if (target.result.os.tag == .macos or target.result.os.tag == .ios) {
        bgfx_module.addIncludePath(b.path(".vendor/bx/include/compat/osx"));
    }
    if (target.result.os.tag == .ios) addAppleSdkPaths(b, bgfx_module);
    for ([_][]const u8{
        ".vendor/bx/include",
        ".vendor/bx/3rdparty",
        ".vendor/bimg/include",
        ".vendor/bimg/3rdparty",
        ".vendor/bimg/3rdparty/astc-encoder/include",
        ".vendor/bimg/3rdparty/iqa/include",
        ".vendor/bimg/3rdparty/tinyexr/deps",
        ".vendor/bgfx/include",
        ".vendor/bgfx/3rdparty",
        ".vendor/bgfx/3rdparty/khronos",
    }) |dir| bgfx_module.addIncludePath(b.path(dir));
    // Two bgfx debug checks keep a hash set per draw and allocate a node for
    // every uniform and sampler set, so a debug build allocates on the frame
    // path where a release build does not and a debug measurement describes a
    // different program. Off here; every other assert stays.
    const base_flags = [_][]const u8{ "-std=c++20", "-fno-strict-aliasing", "-fno-exceptions", "-fno-rtti", "-fno-sanitize=undefined", "-D__STDC_FORMAT_MACROS", "-Wno-date-time", "-DBIMG_CONFIG_PARSE_AVIF=0", "-DBIMG_CONFIG_PARSE_HEIF=0", "-DBIMG_CONFIG_PARSE_EXR=0", "-DBGFX_CONFIG_DEBUG_UNIFORM=0", "-DBGFX_CONFIG_DEBUG_OCCLUSION=0", debug_flag };
    const cxx_flags = std.mem.concat(b.allocator, []const u8, &.{ &base_flags, extra_flags }) catch @panic("oom");
    bgfx_module.addCSourceFile(.{ .file = b.path(".vendor/bx/src/amalgamated.cpp"), .flags = cxx_flags });
    for ([_][]const u8{ "image.cpp", "image_cubemap_filter.cpp", "image_decode.cpp", "image_encode.cpp" }) |file| {
        bgfx_module.addCSourceFile(.{ .file = b.path(b.fmt(".vendor/bimg/src/{s}", .{file})), .flags = cxx_flags });
    }
    if (listFiles(b, ".vendor/bimg/3rdparty/astc-encoder/source", ".cpp")) |astc_files| {
        for (astc_files) |file| bgfx_module.addCSourceFile(.{ .file = b.path(file), .flags = cxx_flags });
    }
    bgfx_module.addIncludePath(b.path(".vendor/bgfx/src"));
    bgfx_module.addCSourceFile(.{
        .file = b.path("adapters/bgfx/bgfx_amalgamated.mm"),
        .flags = std.mem.concat(b.allocator, []const u8, &.{ cxx_flags, &.{"-fno-objc-arc"} }) catch @panic("oom"),
    });
    return b.addLibrary(.{ .name = "bgfx", .linkage = .static, .root_module = bgfx_module });
}

fn buildGlfwLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
    const glfw_module = b.createModule(.{ .target = target, .optimize = optimize });
    glfw_module.link_libc = true;
    glfw_module.addIncludePath(b.path(".vendor/glfw/include"));
    glfw_module.addIncludePath(b.path(".vendor/glfw/src"));
    const glfw_flags = [_][]const u8{"-D_GLFW_COCOA"};
    for ([_][]const u8{
        "context.c",     "egl_context.c",    "init.c",          "input.c",
        "monitor.c",     "null_init.c",      "null_joystick.c", "null_monitor.c",
        "null_window.c", "osmesa_context.c", "platform.c",      "vulkan.c",
        "window.c",      "macos_time.c",     "posix_module.c",  "posix_thread.c",
    }) |file| {
        glfw_module.addCSourceFile(.{ .file = b.path(b.fmt(".vendor/glfw/src/{s}", .{file})), .flags = &glfw_flags });
    }
    for ([_][]const u8{ "cocoa_init.m", "cocoa_joystick.m", "cocoa_monitor.m", "cocoa_window.m", "nsgl_context.m" }) |file| {
        glfw_module.addCSourceFile(.{ .file = b.path(b.fmt(".vendor/glfw/src/{s}", .{file})), .flags = &(glfw_flags ++ [_][]const u8{"-fno-objc-arc"}) });
    }
    return b.addLibrary(.{ .name = "glfw", .linkage = .static, .root_module = glfw_module });
}

fn listFiles(b: *std.Build, dir_path: []const u8, suffix: []const u8) ?[][]const u8 {
    var dir = openDirFromRoot(b, dir_path) orelse return null;
    defer dir.close(b.graph.io);
    var files: std.ArrayList([]const u8) = .empty;
    var it = dir.iterate();
    while (it.next(b.graph.io) catch return null) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.name, suffix)) continue;
        files.append(b.allocator, b.fmt("{s}/{s}", .{ dir_path, entry.name })) catch return null;
    }
    std.mem.sort([]const u8, files.items, {}, struct {
        fn lessThan(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lessThan);
    return files.items;
}

// Every immediate subdirectory of lenses/reference/ is one reference
// lens bundle. Missing the directory entirely (a fresh checkout before
// any reference lens exists) is not an error - an empty list.
/// The mesh writer both catalogues build their geometry with.
fn meshBuildModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    return b.createModule(.{ .root_source_file = b.path("tools/mesh_build.zig"), .target = target, .optimize = optimize });
}

fn listReferenceLenses(b: *std.Build) [][]const u8 {
    return listLensesUnder(b, "lenses/reference");
}

/// Every bundle directly under a directory, in name order, which is what both
/// the reference lenses and the character catalogue are packaged from.
fn listLensesUnder(b: *std.Build, dir_path: []const u8) [][]const u8 {
    var dir = openDirFromRoot(b, dir_path) orelse return &.{};
    defer dir.close(b.graph.io);
    var lenses: std.ArrayList([]const u8) = .empty;
    var it = dir.iterate();
    while (it.next(b.graph.io) catch return &.{}) |entry| {
        if (entry.kind != .directory) continue;
        lenses.append(b.allocator, b.fmt("{s}/{s}", .{ dir_path, entry.name })) catch @panic("oom");
    }
    std.mem.sort([]const u8, lenses.items, {}, struct {
        fn lessThan(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lessThan);
    return lenses.items;
}

/// The mode a shipped slice is built in: the one -Doptimize named, else ReleaseFast, so a
/// library that leaves the checkout is never a debug build unless one was asked for.
fn shipOptimize(b: *std.Build, optimize: std.builtin.OptimizeMode) std.builtin.OptimizeMode {
    return if (userGaveOption(b, "optimize")) optimize else .fast;
}

// A shipped library carries no debug tables: a release build of every compile a client links
// takes strip, which is where nine tenths of the archive's bytes were (Zig keeps -g on at
// ReleaseFast). Symbol tables stay, so a crash log still names the frame.
fn stripShipped(module: *std.Build.Module, optimize: std.builtin.OptimizeMode) void {
    if (optimize == .debug or module.strip == true) return;
    module.strip = true;
    for (module.link_objects.items) |obj| switch (obj) {
        .other_step => |lib| stripShipped(lib.root_module, optimize),
        else => {},
    };
    for (module.import_table.values()) |dep| stripShipped(dep, optimize);
}

fn addIosStep(b: *std.Build, optimize: std.builtin.OptimizeMode, shaderc_exe: ?*std.Build.Step.Compile, flatc_exe: ?*std.Build.Step.Compile) void {
    addIosStepImpl(b, optimize, shaderc_exe, flatc_exe, .{
        .abi = .none,
        .sdk_option_name = "ios-sdk",
        .sdk_name = "iPhoneOS",
        .xcrun_sdk = "iphoneos",
        .install_dir = "ios",
        .step_name = "ios",
        .step_description = "Build gosslens and bgfx static libraries for iOS devices",
    });
}

/// The simulator variant of addIosStep, for exactly the same libraries
/// built against Zig's aarch64-ios-simulator target instead of device -
/// what a conformance run needs, since it proves determinism through a
/// real Swift SDK on a real (if not physical) window without the
/// Apple-ID/device-install gate a device run needs. Kept as one shared
/// implementation rather than a duplicate function: every module/vendor
/// build call below would otherwise drift in lockstep by hand, the same
/// reason a lens's own render passes share one draw-order function
/// instead of one per node kind.
fn addIosSimulatorStep(b: *std.Build, optimize: std.builtin.OptimizeMode, shaderc_exe: ?*std.Build.Step.Compile, flatc_exe: ?*std.Build.Step.Compile) void {
    addIosStepImpl(b, optimize, shaderc_exe, flatc_exe, .{
        .abi = .simulator,
        .sdk_option_name = "ios-simulator-sdk",
        .sdk_name = "iPhoneSimulator",
        .xcrun_sdk = "iphonesimulator",
        .install_dir = "ios-simulator",
        .step_name = "ios-simulator",
        .step_description = "Build gosslens and bgfx static libraries for the iOS Simulator",
    });
}

/// The Intel simulator slice, so the XCFramework's simulator platform
/// runs on an x86_64 Mac too, not only Apple silicon. The release lipos
/// this with the arm64 sim archives into one universal simulator slice.
fn addIosSimulatorX86Step(b: *std.Build, optimize: std.builtin.OptimizeMode, shaderc_exe: ?*std.Build.Step.Compile, flatc_exe: ?*std.Build.Step.Compile) void {
    addIosStepImpl(b, optimize, shaderc_exe, flatc_exe, .{
        .cpu_arch = .x86_64,
        .abi = .simulator,
        .sdk_option_name = "ios-simulator-x86-sdk",
        .sdk_name = "iPhoneSimulator",
        .xcrun_sdk = "iphonesimulator",
        .install_dir = "ios-simulator-x86_64",
        .step_name = "ios-simulator-x86",
        .step_description = "Build gosslens and bgfx static libraries for the iOS Simulator (x86_64, Intel Macs)",
    });
}

const IosStepConfig = struct {
    cpu_arch: std.Target.Cpu.Arch = .aarch64,
    abi: std.Target.Abi,
    sdk_option_name: []const u8,
    sdk_name: []const u8,
    xcrun_sdk: []const u8,
    install_dir: []const u8,
    step_name: []const u8,
    step_description: []const u8,
};

/// Asks xcrun for the SDK path when the option is absent, so `zig build
/// ios-simulator` just works on a Mac with Xcode. Any failure returns null
/// and the caller falls back to its self-documenting error.
fn detectAppleSdk(b: *std.Build, xcrun_sdk: []const u8) ?[]const u8 {
    if (@import("builtin").os.tag != .macos) return null;
    var code: u8 = 0;
    const stdout = b.runAllowFail(
        &.{ "xcrun", "--sdk", xcrun_sdk, "--show-sdk-path" },
        &code,
        .ignore,
    ) catch return null;
    const trimmed = std.mem.trim(u8, stdout, " \r\n\t");
    if (trimmed.len == 0) return null;
    return b.dupe(trimmed);
}

fn addIosStepImpl(b: *std.Build, optimize: std.builtin.OptimizeMode, shaderc_exe: ?*std.Build.Step.Compile, flatc_exe: ?*std.Build.Step.Compile, config: IosStepConfig) void {
    const ios_step = b.step(config.step_name, config.step_description);
    const shaderc_tool = shaderc_exe orelse {
        ios_step.dependOn(&b.addFail("gosslens: shader compiler unavailable, run zig build vendor-sync").step);
        return;
    };
    apple_sdk = b.option([]const u8, config.sdk_option_name, b.fmt("Path to the {s} SDK", .{config.sdk_name})) orelse
        detectAppleSdk(b, config.xcrun_sdk);
    if (apple_sdk == null) {
        const missing = b.addFail(b.fmt(
            "gosslens: run zig build {s} -D{s}=\"$(xcrun --sdk {s} --show-sdk-path)\"",
            .{ config.step_name, config.sdk_option_name, config.xcrun_sdk },
        ));
        ios_step.dependOn(&missing.step);
        return;
    }
    var ios_query: std.Target.Query = .{
        .cpu_arch = config.cpu_arch,
        .os_tag = .ios,
        .abi = config.abi,
    };
    // bx's x86 SIMD needs SSE4.1, which the bare x86_64 baseline lacks;
    // pin the v2 level for the simulator's Intel slice, the same fix the
    // android x86_64 abi uses.
    if (config.cpu_arch == .x86_64) ios_query.cpu_model = .{ .explicit = &std.Target.x86.cpu.x86_64_v2 };
    const ios_target = b.resolveTargetQuery(ios_query);

    const math_ios = b.createModule(.{
        .root_source_file = b.path("core/math/math.zig"),
        .target = ios_target,
        .optimize = optimize,
    });
    const graph_ios = b.createModule(.{
        .root_source_file = b.path("core/graph/graph.zig"),
        .target = ios_target,
        .optimize = optimize,
    });
    const makeup_mesh_ios = b.createModule(.{
        .root_source_file = b.path("core/tracking/makeup_mesh.zig"),
        .target = ios_target,
        .optimize = optimize,
    });
    const face_mesh_topology_ios = b.createModule(.{ .root_source_file = b.path("core/tracking/face_mesh_topology.zig"), .target = ios_target, .optimize = optimize });
    const tracking_cores_ios = trackingCoreModules(b, ios_target, optimize, math_ios);
    const lash_mesh_ios = b.createModule(.{ .root_source_file = b.path("core/tracking/lash_mesh.zig"), .target = ios_target, .optimize = optimize });
    const render_ios = b.createModule(.{
        .root_source_file = b.path("adapters/bgfx/render.zig"),
        .target = ios_target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "math", .module = math_ios },
            .{ .name = "makeup_mesh", .module = makeup_mesh_ios },
            .{ .name = "face_mesh_topology", .module = face_mesh_topology_ios },
            .{ .name = "face_geometry", .module = tracking_cores_ios.face_geometry },
            .{ .name = "lash_mesh", .module = lash_mesh_ios },
        },
    });
    render_ios.addIncludePath(b.path(".vendor/bgfx/include"));
    render_ios.addIncludePath(b.path(".vendor/bx/include"));
    render_ios.link_libc = true;
    addAppleSdkPaths(b, render_ios);
    addBgfxCallbacks(b, render_ios);
    attachC(b, render_ios, "c", "adapters/bgfx/render_c.h");
    render_ios.addImport("shader_blobs", addShaderBlobs(b, shaderc_tool, ios_target, optimize));
    const abi_ios = b.createModule(.{
        .root_source_file = b.path("core/abi/abi.zig"),
        .target = ios_target,
        .optimize = optimize,
        // Zig's own panic backtrace symbolizer needs a dyld introspection
        // symbol iphoneos's SDK stub never exports (device dyld has it,
        // the link-time TBD doesn't); stripped, the library never reaches
        // for it. The ABI reports failures through goss_status, not panics.
        .strip = true,
        .imports = &.{
            .{ .name = "graph", .module = graph_ios },
            .{ .name = "math", .module = math_ios },
            .{ .name = "render", .module = render_ios },
        },
    });
    abi_ios.addImport("face", tracking_cores_ios.face);
    abi_ios.addImport("hand", tracking_cores_ios.hand);
    abi_ios.addImport("pose", tracking_cores_ios.pose);
    abi_ios.addImport("pet", tracking_cores_ios.pet);
    abi_ios.addImport("pet_face", tracking_cores_ios.pet_face);
    abi_ios.addImport("object", tracking_cores_ios.object);
    abi_ios.addImport("face_geometry", tracking_cores_ios.face_geometry);
    abi_ios.addImport("png", pngModule(b, ios_target, optimize));
    abi_ios.addImport("gif", gifModule(b, ios_target, optimize));
    abi_ios.addImport("jpeg", jpegModule(b, ios_target, optimize));
    abi_ios.addImport("color", colorModule(b, ios_target, optimize));
    abi_ios.addImport("media_recording", recordingModule(b, ios_target, optimize, math_ios, null));
    abi_ios.addImport("media", mediaCoreModule(b, ios_target, optimize, math_ios));
    abi_ios.addImport("perception", perceptionModule(b, ios_target, optimize));
    abi_ios.addImport("safety", safetyModule(b, ios_target, optimize));
    abi_ios.addImport("spatial", spatialModule(b, ios_target, optimize, math_ios));
    abi_ios.addImport("fx_host", fxHostModule(b, ios_target, optimize));
    abi_ios.addImport("navmesh", navmeshModule(b, ios_target, optimize));
    abi_ios.addImport("text", textModule(b, ios_target, optimize));
    abi_ios.addImport("memory", memoryModule(b, ios_target, optimize));
    abi_ios.addImport("screen", screenModule(b, ios_target, optimize));
    abi_ios.addImport("screen_capture", screenCaptureModule(b, ios_target, optimize));
    abi_ios.addImport("media_video", mediaVideoModule(b, ios_target, optimize, null));
    abi_ios.addImport("photo", photoModule(b, ios_target, optimize, null));
    const fft_abi_ios = fftModule(b, ios_target, optimize);
    abi_ios.addImport("audio_analysis", audioAnalysisModule(b, ios_target, optimize, fft_abi_ios));
    abi_ios.addImport("audio_mix", audioMixModule(b, ios_target, optimize));
    abi_ios.addImport("sfx", sfxModule(b, ios_target, optimize));
    abi_ios.addImport("music", musicModule(b, ios_target, optimize));
    abi_ios.addImport("barcode", barcodeModule(b, ios_target, optimize));
    abi_ios.addImport("medialib", medialibModule(b, ios_target, optimize));
    abi_ios.addImport("archive", tracking_cores_ios.bundle);
    abi_ios.addImport("edit", editModule(b, ios_target, optimize, fft_abi_ios));
    abi_ios.addImport("qr", qrModule(b, ios_target, optimize));
    abi_ios.addImport("flash", flashModule(b, ios_target, optimize));
    abi_ios.addImport("formant", formantModule(b, ios_target, optimize, fft_abi_ios));
    abi_ios.addImport("voice_convert", voiceConvertModule(b, ios_target, optimize));
    abi_ios.addImport("identity_face", identityFaceModule(b, ios_target, optimize));
    abi_ios.addImport("wardrobe_transfer", wardrobeTransferModule(b, ios_target, optimize));
    abi_ios.addImport("instance_matte", instanceMatteModule(b, ios_target, optimize));
    abi_ios.addImport("pitch", pitchModule(b, ios_target, optimize));
    abi_ios.addImport("separate", separateModule(b, ios_target, optimize, fft_abi_ios));
    abi_ios.addImport("fingerprint", fingerprintModule(b, ios_target, optimize, fft_abi_ios));
    abi_ios.addImport("layout", compositeLayoutModule(b, ios_target, optimize));
    abi_ios.addImport("geo", geoModule(b, ios_target, optimize));
    abi_ios.addImport("world_mesh", worldMeshModule(b, ios_target, optimize));
    abi_ios.addImport("font", fontModule(b, ios_target, optimize));
    abi_ios.addImport("stroke", strokeModule(b, ios_target, optimize));
    abi_ios.addImport("world_board", worldBoardModule(b, ios_target, optimize));
    // Physics, scripting and audio follow their vendor the same way the host
    // build does, so hiding a vendor turns that subsystem into its stub
    // instead of leaving an empty library target that fails to link.
    const have_jolt_ios = vendorHas(b, &.{".vendor/jolt/Jolt/Jolt.h"});
    const have_quickjs_ios = vendorHas(b, &.{".vendor/quickjs-ng/quickjs.h"});
    const have_miniaudio_ios = vendorHas(b, &.{".vendor/miniaudio/miniaudio.h"});
    abi_ios.addImport("physics", physicsModule(b, ios_target, optimize, have_jolt_ios));
    abi_ios.addImport("script", scriptModule(b, ios_target, optimize, have_quickjs_ios));
    abi_ios.addImport("gesture", gestureModule(b, ios_target, optimize));
    abi_ios.addImport("audio_playback", audioPlaybackModule(b, ios_target, optimize, have_miniaudio_ios));
    abi_ios.addImport("particles", particlesModule(b, ios_target, optimize));
    abi_ios.addImport("sph", sphModule(b, ios_target, optimize));
    const lens_manifest_ios = b.createModule(.{
        .root_source_file = b.path("core/lens/manifest.zig"),
        .target = ios_target,
        .optimize = optimize,
    });
    lens_manifest_ios.addImport("material", materialModule(b, ios_target, optimize));
    const lens_trigger_ios = b.createModule(.{
        .root_source_file = b.path("core/lens/trigger.zig"),
        .target = ios_target,
        .optimize = optimize,
        .imports = &.{ .{ .name = "face", .module = tracking_cores_ios.face }, .{ .name = "hand", .module = tracking_cores_ios.hand }, .{ .name = "pose", .module = tracking_cores_ios.pose }, .{ .name = "pet", .module = tracking_cores_ios.pet }, .{ .name = "object", .module = tracking_cores_ios.object } },
    });
    const lens_animation_ios = b.createModule(.{
        .root_source_file = b.path("core/lens/animation.zig"),
        .target = ios_target,
        .optimize = optimize,
    });
    const lens_runtime_ios = b.createModule(.{
        .root_source_file = b.path("core/lens/runtime.zig"),
        .target = ios_target,
        .optimize = optimize,
        .imports = &.{
            .{ .name = "graph", .module = graph_ios },
            .{ .name = "manifest", .module = lens_manifest_ios },
            .{ .name = "trigger", .module = lens_trigger_ios },
            .{ .name = "animation", .module = lens_animation_ios },
            .{ .name = "face", .module = tracking_cores_ios.face },
        },
    });
    abi_ios.addImport("manifest", lens_manifest_ios);
    abi_ios.addImport("trigger", lens_trigger_ios);
    lens_runtime_ios.addImport("logic", logicModule(b, ios_target, optimize, lens_trigger_ios));
    abi_ios.addImport("runtime", lens_runtime_ios);
    const have_inference_stack = vendorHas(b, &.{ ".vendor/litert/tflite/CMakeLists.txt", ".vendor/xnnpack/CMakeLists.txt", ".vendor/fft2d/fftsg2d.c" });
    const inference_ios = have_inference_stack and flatc_exe != null;
    var inference_libs: std.ArrayList(*std.Build.Step.Compile) = .empty;
    if (inference_ios) {
        var family_libs: std.ArrayList(*std.Build.Step.Compile) = .empty;
        const runtime_ios = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/runtime.zig"),
            .target = ios_target,
            .optimize = optimize,
        });
        runtime_ios.link_libc = true;
        runtime_ios.addImport("ml_delegate", b.createModule(.{ .root_source_file = b.path("core/tracking/ml_delegate.zig"), .target = ios_target, .optimize = optimize }));
        runtime_ios.addIncludePath(b.path(".vendor/litert"));
        addAppleSdkPaths(b, runtime_ios);
        attachC(b, runtime_ios, "c", "adapters/tracking/runtime_c.h");
        const tracking_ios = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/tracking.zig"),
            .target = ios_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "bundle", .module = tracking_cores_ios.bundle },
                .{ .name = "runtime", .module = runtime_ios },
                .{ .name = "detector", .module = tracking_cores_ios.detector },
                .{ .name = "sampler", .module = tracking_cores_ios.sampler },
                .{ .name = "face", .module = tracking_cores_ios.face },
                .{ .name = "hand", .module = tracking_cores_ios.hand },
                .{ .name = "pose", .module = tracking_cores_ios.pose },
                .{ .name = "pet", .module = tracking_cores_ios.pet },
                .{ .name = "pet_face", .module = tracking_cores_ios.pet_face },
                .{ .name = "object", .module = tracking_cores_ios.object },
                .{ .name = "tracker", .module = tracking_cores_ios.tracker },
                .{ .name = "graph", .module = graph_ios },
                .{ .name = "math", .module = math_ios },
            },
        });
        abi_ios.addImport("tracking", tracking_ios);
        const segment_ios = b.createModule(.{
            .root_source_file = b.path("core/tracking/segment.zig"),
            .target = ios_target,
            .optimize = optimize,
        });
        const transpose_conv_bias_ios = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/transpose_conv_bias.zig"),
            .target = ios_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "runtime", .module = runtime_ios },
                .{ .name = "segment", .module = segment_ios },
            },
        });
        transpose_conv_bias_ios.link_libc = true;
        transpose_conv_bias_ios.addIncludePath(b.path(".vendor/litert"));
        const segmentation_core_ios = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/segmentation_core.zig"),
            .target = ios_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "runtime", .module = runtime_ios },
                .{ .name = "sampler", .module = tracking_cores_ios.sampler },
                .{ .name = "transpose_conv_bias", .module = transpose_conv_bias_ios },
            },
        });
        const segmentation_ios = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/segmentation.zig"),
            .target = ios_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "sampler", .module = tracking_cores_ios.sampler },
                .{ .name = "math", .module = math_ios },
                .{ .name = "segmentation_core", .module = segmentation_core_ios },
            },
        });
        abi_ios.addImport("segmentation", segmentation_ios);
        const ml_tensor_ios = mlTensorModule(b, ios_target, optimize);
        const ml_engine_ios = mlEngineModule(b, ios_target, optimize, runtime_ios);
        const ml_sample_ios = mlSampleModule(b, ios_target, optimize, tracking_cores_ios.sampler, ml_engine_ios);
        const diffusion_ios = diffusionModule(b, ios_target, optimize, ml_engine_ios, ml_sample_ios, tracking_cores_ios.sampler, math_ios, ml_tensor_ios, false);
        const ml_infer_core_ios = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/ml_infer_core.zig"),
            .target = ios_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "ml_engine", .module = ml_engine_ios },
                .{ .name = "ml_sample", .module = ml_sample_ios },
                .{ .name = "sampler", .module = tracking_cores_ios.sampler },
                .{ .name = "ml_tensor", .module = ml_tensor_ios },
            },
        });
        const ml_infer_ios = b.createModule(.{
            .root_source_file = b.path("adapters/tracking/ml_infer.zig"),
            .target = ios_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "sampler", .module = tracking_cores_ios.sampler },
                .{ .name = "math", .module = math_ios },
                .{ .name = "ml_tensor", .module = ml_tensor_ios },
                .{ .name = "ml_infer_core", .module = ml_infer_core_ios },
            },
        });
        abi_ios.addImport("ml_infer", ml_infer_ios);
        abi_ios.addImport("text_infer", textInferModule(b, ios_target, optimize, ml_infer_ios));
        abi_ios.addImport("diffusion", diffusion_ios);
        const face106_ios = b.createModule(.{
            .root_source_file = b.path("core/tracking/face106.zig"),
            .target = ios_target,
            .optimize = optimize,
            .imports = &.{.{ .name = "face", .module = tracking_cores_ios.face }},
        });
        abi_ios.addImport("face106", face106_ios);
        const beauty_ios_module = b.createModule(.{
            .root_source_file = b.path("adapters/beauty/beauty.zig"),
            .target = ios_target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "face", .module = tracking_cores_ios.face },
                .{ .name = "face106", .module = face106_ios },
            },
        });
        abi_ios.addImport("beauty", beauty_ios_module);
        const protoc_exe = addProtocTool(b);
        for ([_]*std.Build.Step.Compile{
            buildTfliteLib(b, ios_target, optimize, flatc_exe.?, null, protoc_exe),
            buildXnnpackLib(b, ios_target, optimize, null, &family_libs),
            buildAbseilLib(b, ios_target, optimize, null),
            buildRuyLib(b, ios_target, optimize, null),
            buildFarmhashLib(b, ios_target, optimize, null),
            buildFlatbuffersLib(b, ios_target, optimize, null),
            buildGpupixelLib(b, ios_target, optimize, null),
            buildLibyuvLib(b, ios_target, optimize, null),
            buildFft2dLib(b, ios_target, optimize, null),
            buildCpuinfoLib(b, ios_target, optimize, null),
            buildPthreadpoolLib(b, ios_target, optimize, null),
        }) |lib| {
            inference_libs.append(b.allocator, lib) catch @panic("oom");
        }
        inference_libs.appendSlice(b.allocator, family_libs.items) catch @panic("oom");
        // gpupixel links this lib internally already; installing it
        // separately is what makes zig-out/<target>/libangle.a exist for
        // Xcode's own -langle (zig's cache dedupes the real compile).
        // Both device and simulator: the demo links -langle on either SDK.
        inference_libs.append(b.allocator, buildAngleLib(b, ios_target, optimize)) catch @panic("oom");
    } else {
        abi_ios.addImport("tracking", trackingStubModule(b, ios_target, optimize, tracking_cores_ios.face, tracking_cores_ios.hand, tracking_cores_ios.pose, tracking_cores_ios.pet, tracking_cores_ios.pet_face, tracking_cores_ios.object, math_ios));
        abi_ios.addImport("segmentation", segmentationStubModule(b, ios_target, optimize, math_ios));
        const stub_ml_tensor_ios = mlTensorModule(b, ios_target, optimize);
        const stub_ml_infer_ios = mlInferOnnxModule(b, ios_target, optimize, math_ios, stub_ml_tensor_ios, tracking_cores_ios.sampler);
        abi_ios.addImport("ml_infer", stub_ml_infer_ios);
        abi_ios.addImport("text_infer", textInferModule(b, ios_target, optimize, stub_ml_infer_ios));
        abi_ios.addImport("diffusion", diffusionOnnxModule(b, ios_target, optimize, math_ios, stub_ml_tensor_ios, tracking_cores_ios.sampler));
        abi_ios.addImport("beauty", beautyStubModule(b, ios_target, optimize, tracking_cores_ios.face));
    }
    const have_cgltf_ios = vendorHas(b, &.{".vendor/cgltf/cgltf.h"});
    const gltf_ios = if (have_cgltf_ios) gltfModule(b, ios_target, optimize, math_ios) else null;
    const ios_asset = realAssetModules(b, ios_target, optimize, gltf_ios);
    abi_ios.addImport("image", ios_asset.image);
    render_ios.addImport("image", ios_asset.image);
    abi_ios.addImport("asset", ios_asset.asset);
    if (gltf_ios) |gm| abi_ios.addImport("gltf", gm);
    const gosslens_ios = b.addLibrary(.{
        .name = "gosslens",
        .linkage = .static,
        .root_module = abi_ios,
    });
    const bgfx_ios = buildBgfxLib(b, ios_target, optimize);
    var device_libs: std.ArrayList(*std.Build.Step.Compile) = .empty;
    device_libs.appendSlice(b.allocator, &.{ gosslens_ios, bgfx_ios }) catch @panic("oom");
    device_libs.appendSlice(b.allocator, inference_libs.items) catch @panic("oom");
    // Scripting and physics link into gosslens as their own static libs the
    // same way angle links into gpupixel; install them beside it so a consumer
    // links a complete set instead of two archives stranded in the cache. Zig
    // dedupes these against the compiles the script and physics modules linked.
    if (have_quickjs_ios) device_libs.append(b.allocator, buildQuickjsLib(b, ios_target, optimize)) catch @panic("oom");
    if (have_jolt_ios) device_libs.append(b.allocator, buildJoltLib(b, ios_target, optimize)) catch @panic("oom");
    // Apple's linker requires 8-byte archive member alignment; the system
    // ranlib rewrites zig's archives into the accepted layout.
    for (device_libs.items) |lib| {
        stripShipped(lib.root_module, optimize);
        const install = b.addInstallArtifact(lib, .{ .dest_dir = .{ .override = .{ .custom = config.install_dir } } });
        const fix = b.addSystemCommand(&.{"ranlib"});
        fix.addFileArg(b.graph.path(.install_prefix, b.pathJoin(&.{ config.install_dir, lib.out_filename })));
        fix.step.dependOn(&install.step);
        ios_step.dependOn(&fix.step);
    }
}

// The shader toolchain: bgfx's shaderc compiled from the vendored tree for
// the host, emitting spirv, msl, essl, and glsl. WGSL support compiles out
// gracefully without tint, per the tool's own include guard.
fn addShadercTool(b: *std.Build, optimize: std.builtin.OptimizeMode) ?*std.Build.Step.Compile {
    _ = optimize;
    const step = b.step("shaderc", "Build the shader compiler from the vendored bgfx tree");
    if (!vendorHas(b, &.{".vendor/bgfx/tools/shaderc/shaderc.cpp"})) {
        step.dependOn(&b.addFail("gosslens: .vendor/bgfx missing, run zig build vendor-sync").step);
        return null;
    }
    const target = b.graph.host;
    const opt: std.builtin.OptimizeMode = .fast;

    const bgfx_dir = ".vendor/bgfx";
    const spirv_tools = ".vendor/bgfx/3rdparty/spirv-tools";
    const spirv_headers = ".vendor/bgfx/3rdparty/spirv-headers";
    const glslang = ".vendor/bgfx/3rdparty/glslang";
    const glsl_optimizer = ".vendor/bgfx/3rdparty/glsl-optimizer";
    const fcpp_dir = ".vendor/bgfx/3rdparty/fcpp";
    const spirv_cross = ".vendor/bgfx/3rdparty/spirv-cross";

    // shaderc.h defaults SHADERC_CONFIG_HAS_DXC on for both Windows and
    // Linux, assuming a DXC install neither this vendor tree nor this
    // build provides (shaderc_dxil.cpp then reaches for <unknwnbase.h>,
    // a Windows SDK header, and fails outright on Linux). We only ever
    // emit metal/spirv/essl, never DXIL/D3D12, so it's a straight cut.
    const cxx17 = [_][]const u8{ "-std=c++20", "-fno-exceptions", "-fno-strict-aliasing", "-fno-sanitize=undefined", "-w", "-DBX_CONFIG_DEBUG=0", "-D__STDC_FORMAT_MACROS", "-DSHADERC_CONFIG_HAS_DXC=0" };
    const c_flags = [_][]const u8{ "-fno-sanitize=undefined", "-w" };

    const spirv_opt_module = b.createModule(.{ .target = target, .optimize = opt });
    spirv_opt_module.link_libcpp = true;
    for ([_][]const u8{ spirv_tools, spirv_tools ++ "/include", spirv_tools ++ "/include/generated", spirv_tools ++ "/source", spirv_headers ++ "/include" }) |dir| {
        spirv_opt_module.addIncludePath(b.path(dir));
    }
    addCxxDir(b, spirv_opt_module, spirv_tools ++ "/source", &cxx17, &.{"mimalloc.cpp"});
    for ([_][]const u8{ "source/opt", "source/reduce", "source/val", "source/util" }) |dir| {
        addCxxDir(b, spirv_opt_module, b.fmt("{s}/{s}", .{ spirv_tools, dir }), &cxx17, &.{});
    }
    const spirv_opt_lib = b.addLibrary(.{ .name = "spirv-opt", .linkage = .static, .root_module = spirv_opt_module });

    const spirv_cross_module = b.createModule(.{ .target = target, .optimize = opt });
    spirv_cross_module.link_libcpp = true;
    spirv_cross_module.addCMacro("SPIRV_CROSS_EXCEPTIONS_TO_ASSERTIONS", "");
    spirv_cross_module.addIncludePath(b.path(spirv_cross ++ "/include"));
    for ([_][]const u8{ "spirv_cfg.cpp", "spirv_cpp.cpp", "spirv_cross.cpp", "spirv_cross_parsed_ir.cpp", "spirv_cross_util.cpp", "spirv_glsl.cpp", "spirv_hlsl.cpp", "spirv_msl.cpp", "spirv_parser.cpp", "spirv_reflect.cpp" }) |file| {
        spirv_cross_module.addCSourceFile(.{ .file = b.path(b.fmt("{s}/{s}", .{ spirv_cross, file })), .flags = &cxx17 });
    }
    const spirv_cross_lib = b.addLibrary(.{ .name = "spirv-cross", .linkage = .static, .root_module = spirv_cross_module });

    // Google's Tint (SPIR-V -> WGSL only; every other reader/writer this
    // library can do is off). shaderc.h's own SHADERC_CONFIG_HAS_TINT
    // guard auto-detects <tint/api/tint.h> on the include path, so
    // linking this in is the only integration work needed. Source is
    // already vendored under bgfx's own 3rdparty/dawn (file globs and
    // defines mirror bgfx's own shaderc.lua); protobuf/abseil-cpp,
    // which that script lists as include dirs, aren't vendored here and
    // aren't referenced by the utils/lang-core/lang-spirv/lang-wgsl/api
    // subset this build actually compiles. spirv-tools' own
    // include/generated (core_tables_header.inc and friends) is added
    // here too - already vendored, just not on bgfx's own tint include
    // list.
    const tint_dir = bgfx_dir ++ "/3rdparty/dawn";
    const tint_module = b.createModule(.{ .target = target, .optimize = opt });
    tint_module.link_libcpp = true;
    for ([_][]const u8{ tint_dir, tint_dir ++ "/src/tint", spirv_tools, spirv_tools ++ "/include", spirv_tools ++ "/include/generated", spirv_headers ++ "/include" }) |dir| {
        tint_module.addIncludePath(b.path(dir));
    }
    tint_module.addCMacro("TINT_BUILD_GLSL_WRITER", "0");
    tint_module.addCMacro("TINT_BUILD_HLSL_WRITER", "0");
    tint_module.addCMacro("TINT_BUILD_MSL_WRITER", "0");
    tint_module.addCMacro("TINT_BUILD_NULL_WRITER", "0");
    tint_module.addCMacro("TINT_BUILD_SPV_READER", "1");
    tint_module.addCMacro("TINT_BUILD_SPV_WRITER", "0");
    tint_module.addCMacro("TINT_BUILD_WGSL_READER", "0");
    tint_module.addCMacro("TINT_BUILD_WGSL_WRITER", "1");
    tint_module.addCMacro("TINT_BUILD_IS_LINUX", if (target.result.os.tag == .linux) "1" else "0");
    tint_module.addCMacro("TINT_BUILD_IS_MAC", if (target.result.os.tag == .macos) "1" else "0");
    tint_module.addCMacro("TINT_BUILD_IS_WIN", if (target.result.os.tag == .windows) "1" else "0");
    tint_module.addCMacro("TINT_ENABLE_IR_VALIDATION", "0");
    var tint_sources: std.ArrayList([]const u8) = .empty;
    const tint_excludes = [_][]const u8{ "_test.cc", "_bench.cc", "fuzz" };
    for ([_][]const u8{ "src/tint/utils", "src/tint/lang/core", "src/tint/lang/spirv", "src/tint/lang/wgsl", "src/tint/api" }) |sub| {
        listFilesRecursive(b, b.fmt("{s}/{s}", .{ tint_dir, sub }), ".cc", &tint_excludes, &tint_sources);
    }
    std.mem.sort([]const u8, tint_sources.items, {}, struct {
        fn lessThan(_: void, x: []const u8, y: []const u8) bool {
            return std.mem.lessThan(u8, x, y);
        }
    }.lessThan);
    for (tint_sources.items) |file| {
        tint_module.addCSourceFile(.{ .file = b.path(file), .flags = &cxx17 });
    }
    const tint_lib = b.addLibrary(.{ .name = "tint", .linkage = .static, .root_module = tint_module });

    const glslang_module = b.createModule(.{ .target = target, .optimize = opt });
    glslang_module.link_libcpp = true;
    glslang_module.addCMacro("ENABLE_OPT", "1");
    glslang_module.addCMacro("ENABLE_HLSL", "1");
    for ([_][]const u8{ glslang, ".vendor/bgfx/3rdparty", spirv_tools ++ "/include", spirv_tools ++ "/source" }) |dir| {
        glslang_module.addIncludePath(b.path(dir));
    }
    // glslang keeps its host abstraction in one directory per host family;
    // the Unix source does not compile against a windows libc.
    const glslang_os = if (target.result.os.tag == .windows) "glslang/OSDependent/Windows" else "glslang/OSDependent/Unix";
    for ([_][]const u8{ "glslang/MachineIndependent", "glslang/MachineIndependent/preprocessor", "glslang/GenericCodeGen", "glslang/ResourceLimits", glslang_os, "glslang/HLSL", "SPIRV" }) |dir| {
        addCxxDir(b, glslang_module, b.fmt("{s}/{s}", .{ glslang, dir }), &cxx17, &.{});
    }
    const glslang_lib = b.addLibrary(.{ .name = "glslang", .linkage = .static, .root_module = glslang_module });

    const glslopt_module = b.createModule(.{ .target = target, .optimize = opt });
    glslopt_module.link_libcpp = true;
    for ([_][]const u8{ glsl_optimizer ++ "/src", glsl_optimizer ++ "/include", glsl_optimizer ++ "/src/mesa", glsl_optimizer ++ "/src/mapi", glsl_optimizer ++ "/src/glsl" }) |dir| {
        glslopt_module.addIncludePath(b.path(dir));
    }
    addCxxDir(b, glslopt_module, glsl_optimizer ++ "/src/glsl", &cxx17, &.{ "ir_set_program_inouts.cpp", "main.cpp", "builtin_stubs.cpp" });
    for ([_][]const u8{ "src/glsl/glcpp/glcpp-lex.c", "src/glsl/glcpp/glcpp-parse.c", "src/glsl/glcpp/pp.c", "src/glsl/strtod.c", "src/mesa/main/imports.c", "src/mesa/program/prog_hash_table.c", "src/mesa/program/symbol_table.c", "src/util/hash_table.c", "src/util/ralloc.c" }) |file| {
        glslopt_module.addCSourceFile(.{ .file = b.path(b.fmt("{s}/{s}", .{ glsl_optimizer, file })), .flags = &c_flags });
    }
    const glslopt_lib = b.addLibrary(.{ .name = "glsl-optimizer", .linkage = .static, .root_module = glslopt_module });

    const fcpp_module = b.createModule(.{ .target = target, .optimize = opt });
    fcpp_module.link_libc = true;
    fcpp_module.addCMacro("NINCLUDE", "64");
    fcpp_module.addCMacro("NWORK", "65536");
    fcpp_module.addCMacro("NBUFF", "65536");
    fcpp_module.addCMacro("OLD_PREPROCESSOR", "0");
    fcpp_module.addIncludePath(b.path(fcpp_dir));
    for ([_][]const u8{ "cpp1.c", "cpp2.c", "cpp3.c", "cpp4.c", "cpp5.c", "cpp6.c" }) |file| {
        fcpp_module.addCSourceFile(.{ .file = b.path(b.fmt("{s}/{s}", .{ fcpp_dir, file })), .flags = &c_flags });
    }
    const fcpp_lib = b.addLibrary(.{ .name = "fcpp", .linkage = .static, .root_module = fcpp_module });

    const shaderc_module = b.createModule(.{ .target = target, .optimize = opt });
    shaderc_module.link_libcpp = true;
    for ([_][]const u8{
        ".vendor/bimg/include",
        bgfx_dir ++ "/include",
        ".vendor/bx/include",
        bgfx_dir ++ "/3rdparty/directx-headers/include/directx",
        fcpp_dir,
        glslang ++ "/glslang/Public",
        glslang ++ "/glslang/Include",
        glslang,
        glsl_optimizer ++ "/include",
        glsl_optimizer ++ "/src/glsl",
        spirv_tools ++ "/include",
        spirv_cross,
        spirv_cross ++ "/include",
        spirv_headers ++ "/include",
        tint_dir,
        // shaderc_wgsl.cpp includes the public <tint/api/tint.h>, which
        // resolves against src/ (tint/api/tint.h = src/tint/api/tint.h)
        // - different from Tint's own internal files, which use paths
        // relative to src/tint/ (the tint_module build above).
        tint_dir ++ "/src",
    }) |dir| {
        shaderc_module.addIncludePath(b.path(dir));
    }
    if (target.result.os.tag == .macos) {
        shaderc_module.addIncludePath(b.path(".vendor/bx/include/compat/osx"));
    }
    addCxxDir(b, shaderc_module, bgfx_dir ++ "/tools/shaderc", &cxx17, &.{});
    shaderc_module.addCSourceFile(.{ .file = b.path(bgfx_dir ++ "/src/vertexlayout.cpp"), .flags = &cxx17 });
    shaderc_module.addCSourceFile(.{ .file = b.path(bgfx_dir ++ "/src/shader.cpp"), .flags = &cxx17 });
    if (target.result.os.tag == .windows) {
        // Two bx assumptions the mingw crt breaks: its directory reader is
        // POSIX-only, and shaderc needs only bx::stat from outside it; and
        // filepath.cpp declares GetModuleFileNameA itself unless windows.h
        // got there first, which only the amalgamated unit does.
        shaderc_module.addCMacro("BX_CONFIG_CRT_DIRECTORY_READER", "0");
        addCxxDir(b, shaderc_module, ".vendor/bx/src", &cxx17, &.{"amalgamated.cpp"});
    } else {
        shaderc_module.addCSourceFile(.{ .file = b.path(".vendor/bx/src/amalgamated.cpp"), .flags = &cxx17 });
    }
    // shaderc calls none of bimg's texture encoders, whose third-party
    // sources this build does not vendor. Mach-O and ELF drop the unreferenced
    // object; a COFF link resolves every symbol it names, so windows takes the
    // decoders alone, and the wic parser the decode table always names.
    const bimg_sources: []const []const u8 = if (target.result.os.tag == .windows)
        &.{ "image.cpp", "image_cubemap_filter.cpp", "image_decode.cpp", "image_decode_wic.cpp" }
    else
        &.{ "image.cpp", "image_cubemap_filter.cpp", "image_decode.cpp", "image_encode.cpp" };
    for (bimg_sources) |file| {
        shaderc_module.addCSourceFile(.{ .file = b.path(b.fmt(".vendor/bimg/src/{s}", .{file})), .flags = &cxx17 });
    }
    for ([_][]const u8{
        ".vendor/bimg/3rdparty",
        ".vendor/bimg/3rdparty/astc-encoder/include",
        ".vendor/bimg/3rdparty/iqa/include",
        ".vendor/bimg/3rdparty/tinyexr/deps",
    }) |dir| {
        shaderc_module.addIncludePath(b.path(dir));
    }
    if (listFiles(b, ".vendor/bimg/3rdparty/astc-encoder/source", ".cpp")) |astc_files| {
        for (astc_files) |file| shaderc_module.addCSourceFile(.{ .file = b.path(file), .flags = &cxx17 });
    }
    shaderc_module.addCMacro("BIMG_CONFIG_PARSE_AVIF", "0");
    shaderc_module.addCMacro("BIMG_CONFIG_PARSE_HEIF", "0");
    shaderc_module.addCMacro("BIMG_CONFIG_PARSE_EXR", "0");
    // Off, so the wic parser compiles as its stub and shaderc needs no COM.
    if (target.result.os.tag == .windows) shaderc_module.addCMacro("BIMG_CONFIG_PARSE_WIC", "0");

    const shaderc_exe = b.addExecutable(.{ .name = "shaderc", .root_module = shaderc_module });
    shaderc_module.linkLibrary(fcpp_lib);
    shaderc_module.linkLibrary(glslang_lib);
    shaderc_module.linkLibrary(glslopt_lib);
    shaderc_module.linkLibrary(spirv_opt_lib);
    shaderc_module.linkLibrary(spirv_cross_lib);
    shaderc_module.linkLibrary(tint_lib);
    step.dependOn(&b.addInstallArtifact(shaderc_exe, .{}).step);
    return shaderc_exe;
}

const EmToolchain = struct {
    em_plus_plus: []const u8,
    em_root: []const u8,
    em_python: []const u8,
    em_llvm_root: []const u8,
    em_config: []const u8,
    node_exe: []const u8,
};

// The vendored, opt-in emscripten toolchain's real paths, or null if it
// isn't synced (run: zig build vendor-sync -- --only emscripten &&
// zig build vendor-sync -- --only emscripten-python) or node is missing
// from PATH.
fn emscriptenToolchain(b: *std.Build) ?EmToolchain {
    if (!vendorHas(b, &.{".vendor/emscripten/emscripten/em++"})) return null;
    // emscripten-python is a mac-only vendor (host_optional in its pin;
    // upstream ships no linux python dep - emsdk on linux runs on the
    // system interpreter), so where its sync was legitimately skipped,
    // fall back to PATH's python3 instead of failing forever.
    const em_python = blk: {
        if (!vendorHas(b, &.{".vendor/emscripten-python/bin/python3"})) {
            const system_python = findProgram(b, &.{"python3"}) catch return null;
            break :blk system_python;
        }
        break :blk fromRoot(b, ".vendor/emscripten-python/bin/python3");
    };
    const node_exe = findProgram(b, &.{"node"}) catch return null;
    return .{
        .em_plus_plus = fromRoot(b, ".vendor/emscripten/emscripten/em++"),
        .em_root = fromRoot(b, ".vendor/emscripten"),
        .em_python = em_python,
        .em_llvm_root = fromRoot(b, ".vendor/emscripten/bin"),
        .em_config = fromRoot(b, "adapters/bgfx/em_config_empty"),
        .node_exe = node_exe,
    };
}

fn setEmEnv(run: *std.Build.Step.Run, em: EmToolchain) void {
    run.setEnvironmentVariable("EMSDK_PYTHON", em.em_python);
    run.setEnvironmentVariable("EM_CONFIG", em.em_config);
    run.setEnvironmentVariable("EM_NODE_JS", em.node_exe);
    run.setEnvironmentVariable("EM_BINARYEN_ROOT", em.em_root);
    run.setEnvironmentVariable("EM_LLVM_ROOT", em.em_llvm_root);
}

fn addEmPlusPlusCompile(b: *std.Build, em: EmToolchain, src: []const u8, cxx_flags: []const []const u8, include_dirs: []const []const u8) std.Build.LazyPath {
    const run = b.addSystemCommand(&.{em.em_plus_plus});
    setEmEnv(run, em);
    run.addArgs(cxx_flags);
    for (include_dirs) |dir| {
        run.addArg("-I");
        run.addDirectoryArg(b.path(dir));
    }
    run.addArg("-c");
    run.addFileArg(b.path(src));
    run.addArg("-o");
    const obj_name = b.fmt("{s}.o", .{std.fs.path.stem(src)});
    return run.addOutputFileArg(obj_name);
}

// bgfx, bx, bimg, and astc-encoder for wasm32-emscripten, plus whatever
// extra_sources the caller needs compiled alongside them - every caller
// wants the same real GL backend under it, just a different driver on
// top. webgpu additionally compiles in BGFX_CONFIG_RENDERER_WEBGPU, an
// explicit per-caller opt-in rather than a shared default, since the
// matching --use-port=emdawnwebgpu link flag is only added by whichever
// caller wants this backend; the GLES-only production wasm-emscripten
// step must never regress if this one caller's own needs change.
fn addBgfxWasmObjects(b: *std.Build, em: EmToolchain, extra_sources: []const []const u8, webgpu: bool) std.ArrayList(std.Build.LazyPath) {
    var cxx_flags: std.ArrayList([]const u8) = .empty;
    cxx_flags.appendSlice(b.allocator, &.{
        "-std=c++20",
        "-fno-strict-aliasing",
        "-fno-exceptions",
        "-fno-rtti",
        "-Wno-date-time",
        "-D__STDC_FORMAT_MACROS",
        "-DBIMG_CONFIG_PARSE_AVIF=0",
        "-DBIMG_CONFIG_PARSE_HEIF=0",
        "-DBIMG_CONFIG_PARSE_EXR=0",
        "-DBX_CONFIG_DEBUG=0",
    }) catch @panic("oom");
    if (webgpu) cxx_flags.append(b.allocator, "-DBGFX_CONFIG_RENDERER_WEBGPU=1") catch @panic("oom");
    const include_dirs = [_][]const u8{
        ".vendor/bx/include",
        ".vendor/bx/3rdparty",
        ".vendor/bimg/include",
        ".vendor/bimg/3rdparty",
        ".vendor/bimg/3rdparty/astc-encoder/include",
        ".vendor/bimg/3rdparty/iqa/include",
        ".vendor/bimg/3rdparty/tinyexr/deps",
        ".vendor/bgfx/include",
        ".vendor/bgfx/3rdparty",
        ".vendor/bgfx/3rdparty/khronos",
        ".vendor/bgfx/src",
    };

    var sources: std.ArrayList([]const u8) = .empty;
    sources.append(b.allocator, ".vendor/bgfx/src/amalgamated.cpp") catch @panic("oom");
    sources.append(b.allocator, ".vendor/bx/src/amalgamated.cpp") catch @panic("oom");
    for ([_][]const u8{ "image", "image_cubemap_filter", "image_decode", "image_encode" }) |name| {
        sources.append(b.allocator, b.fmt(".vendor/bimg/src/{s}.cpp", .{name})) catch @panic("oom");
    }
    if (listFiles(b, ".vendor/bimg/3rdparty/astc-encoder/source", ".cpp")) |astc_sources| {
        sources.appendSlice(b.allocator, astc_sources) catch @panic("oom");
    }
    sources.appendSlice(b.allocator, extra_sources) catch @panic("oom");

    var objects: std.ArrayList(std.Build.LazyPath) = .empty;
    for (sources.items) |src| {
        objects.append(b.allocator, addEmPlusPlusCompile(b, em, src, cxx_flags.items, &include_dirs)) catch @panic("oom");
    }
    return objects;
}

// The real web core (abi.zig + render.zig, real bgfx underneath, not
// render_stub.zig), built and linked into one wasm-emscripten module.
// Shared by both the WebGL2 (wasm-emscripten) and WebGPU
// (wasm-emscripten-webgpu) artifacts - identical Zig module graph and
// shader toolchain either way, differing only in which bgfx renderer
// backend gets compiled into the C++ objects (addBgfxWasmObjects's own
// `webgpu` flag) and the final em++ link flags. See the dual-artifact
// rationale at this function's call site in the top-level build graph.
fn addWasmEmscriptenStep(b: *std.Build, step: *std.Build.Step, shaderc_exe: ?*std.Build.Step.Compile, webgpu: bool) void {
    const em = emscriptenToolchain(b);
    if (em == null) {
        step.dependOn(&b.addFail("gosslens: emscripten vendors not synced; run: zig build vendor-sync -- --only emscripten && zig build vendor-sync -- --only emscripten-python").step);
        return;
    }
    if (shaderc_exe == null) {
        step.dependOn(&b.addFail("gosslens: shader compiler unavailable, run zig build vendor-sync").step);
        return;
    }
    const em_target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .emscripten });
    const math_em = emMathModule(b, em_target);
    const graph_em = b.createModule(.{ .root_source_file = b.path("core/graph/graph.zig"), .target = em_target, .optimize = .small });
    const shader_blobs_em = addShaderBlobs(b, shaderc_exe.?, em_target, .small);
    const makeup_mesh_em = b.createModule(.{ .root_source_file = b.path("core/tracking/makeup_mesh.zig"), .target = em_target, .optimize = .small });
    const face_mesh_topology_em = b.createModule(.{ .root_source_file = b.path("core/tracking/face_mesh_topology.zig"), .target = em_target, .optimize = .small });
    const tracking_cores_em = emTrackingCores(b, em_target, math_em);
    const lash_mesh_em = b.createModule(.{ .root_source_file = b.path("core/tracking/lash_mesh.zig"), .target = em_target, .optimize = .small });
    const render_em = b.createModule(.{
        .root_source_file = b.path("adapters/bgfx/render.zig"),
        .target = em_target,
        .optimize = .small,
        .imports = &.{
            .{ .name = "math", .module = math_em },
            .{ .name = "shader_blobs", .module = shader_blobs_em },
            .{ .name = "makeup_mesh", .module = makeup_mesh_em },
            .{ .name = "face_mesh_topology", .module = face_mesh_topology_em },
            .{ .name = "face_geometry", .module = tracking_cores_em.face_geometry },
            .{ .name = "lash_mesh", .module = lash_mesh_em },
        },
    });
    render_em.addIncludePath(b.path(".vendor/bgfx/include"));
    render_em.addIncludePath(b.path(".vendor/bx/include"));
    render_em.addSystemIncludePath(b.path(".vendor/emscripten/emscripten/cache/sysroot/include"));
    addBgfxCallbacks(b, render_em);
    attachC(b, render_em, "c", "adapters/bgfx/render_c.h");

    const abi_em = b.createModule(.{
        .root_source_file = b.path("core/abi/abi.zig"),
        .target = em_target,
        .optimize = .small,
        .imports = &.{
            .{ .name = "graph", .module = graph_em },
            .{ .name = "math", .module = math_em },
            .{ .name = "render", .module = render_em },
        },
    });
    // abiAllocator()'s std.heap.c_allocator branch on web needs
    // real libc linkage - symbol resolution happens later at
    // the em++ link step regardless, same as render_em's own
    // sysroot include path below.
    abi_em.link_libc = true;
    abi_em.addImport("face", tracking_cores_em.face);
    abi_em.addImport("hand", tracking_cores_em.hand);
    abi_em.addImport("pose", tracking_cores_em.pose);
    abi_em.addImport("pet", tracking_cores_em.pet);
    abi_em.addImport("pet_face", tracking_cores_em.pet_face);
    abi_em.addImport("object", tracking_cores_em.object);
    abi_em.addImport("face_geometry", tracking_cores_em.face_geometry);
    abi_em.addImport("png", pngModule(b, em_target, .small));
    abi_em.addImport("gif", gifModule(b, em_target, .small));
    abi_em.addImport("jpeg", jpegModule(b, em_target, .small));
    abi_em.addImport("color", colorModule(b, em_target, .small));
    abi_em.addImport("media_recording", recordingModule(b, em_target, .small, math_em, null));
    abi_em.addImport("media", mediaCoreModule(b, em_target, .small, math_em));
    abi_em.addImport("perception", perceptionModule(b, em_target, .small));
    abi_em.addImport("safety", safetyModule(b, em_target, .small));
    abi_em.addImport("spatial", spatialModule(b, em_target, .small, math_em));
    abi_em.addImport("fx_host", fxHostModule(b, em_target, .small));
    abi_em.addImport("navmesh", navmeshModule(b, em_target, .small));
    abi_em.addImport("text", textModule(b, em_target, .small));
    abi_em.addImport("memory", memoryModule(b, em_target, .small));
    abi_em.addImport("screen", screenModule(b, em_target, .small));
    abi_em.addImport("screen_capture", screenCaptureModule(b, em_target, .small));
    abi_em.addImport("media_video", mediaVideoModule(b, em_target, .small, null));
    abi_em.addImport("photo", photoModule(b, em_target, .small, null));
    const fft_abi_em = fftModule(b, em_target, .small);
    abi_em.addImport("audio_analysis", audioAnalysisModule(b, em_target, .small, fft_abi_em));
    abi_em.addImport("audio_mix", audioMixModule(b, em_target, .small));
    abi_em.addImport("sfx", sfxModule(b, em_target, .small));
    abi_em.addImport("music", musicModule(b, em_target, .small));
    abi_em.addImport("barcode", barcodeModule(b, em_target, .small));
    abi_em.addImport("medialib", medialibModule(b, em_target, .small));
    abi_em.addImport("archive", b.createModule(.{ .root_source_file = b.path("core/tracking/bundle.zig"), .target = em_target, .optimize = .small }));
    abi_em.addImport("edit", editModule(b, em_target, .small, fft_abi_em));
    abi_em.addImport("qr", qrModule(b, em_target, .small));
    abi_em.addImport("flash", flashModule(b, em_target, .small));
    abi_em.addImport("formant", formantModule(b, em_target, .small, fft_abi_em));
    abi_em.addImport("voice_convert", voiceConvertModule(b, em_target, .small));
    abi_em.addImport("identity_face", identityFaceModule(b, em_target, .small));
    abi_em.addImport("wardrobe_transfer", wardrobeTransferModule(b, em_target, .small));
    abi_em.addImport("instance_matte", instanceMatteModule(b, em_target, .small));
    abi_em.addImport("pitch", pitchModule(b, em_target, .small));
    abi_em.addImport("separate", separateModule(b, em_target, .small, fft_abi_em));
    abi_em.addImport("fingerprint", fingerprintModule(b, em_target, .small, fft_abi_em));
    abi_em.addImport("layout", compositeLayoutModule(b, em_target, .small));
    abi_em.addImport("geo", geoModule(b, em_target, .small));
    abi_em.addImport("world_mesh", worldMeshModule(b, em_target, .small));
    abi_em.addImport("font", fontModule(b, em_target, .small));
    abi_em.addImport("stroke", strokeModule(b, em_target, .small));
    abi_em.addImport("world_board", worldBoardModule(b, em_target, .small));
    abi_em.addImport("physics", physicsModule(b, em_target, .small, true));
    abi_em.addImport("script", scriptModule(b, em_target, .small, true));
    abi_em.addImport("gesture", gestureModule(b, em_target, .small));
    abi_em.addImport("audio_playback", audioPlaybackModule(b, em_target, .small, true));
    abi_em.addImport("particles", particlesModule(b, em_target, .small));
    abi_em.addImport("sph", sphModule(b, em_target, .small));
    abi_em.addImport("tracking", trackingStubModule(b, em_target, .small, tracking_cores_em.face, tracking_cores_em.hand, tracking_cores_em.pose, tracking_cores_em.pet, tracking_cores_em.pet_face, tracking_cores_em.object, math_em));
    abi_em.addImport("segmentation", segmentationStubModule(b, em_target, .small, math_em));
    const stub_ml_tensor_em = mlTensorModule(b, em_target, .small);
    const sync_chain_em = syncMlChain(b, em_target, .small, tracking_cores_em.sampler);
    const ml_infer_em = mlInferSyncModule(b, em_target, .small, math_em, stub_ml_tensor_em, tracking_cores_em.sampler, sync_chain_em);
    abi_em.addImport("ml_infer", ml_infer_em);
    abi_em.addImport("text_infer", textInferModule(b, em_target, .small, ml_infer_em));
    abi_em.addImport("diffusion", diffusionModule(b, em_target, .small, sync_chain_em.engine, sync_chain_em.sample, tracking_cores_em.sampler, math_em, stub_ml_tensor_em, true));
    abi_em.addImport("beauty", beautyStubModule(b, em_target, .small, tracking_cores_em.face));
    // Web's own beauty.reshape dispatch needs the 106-point
    // contour directly (no gpupixel bridge to hand raw
    // landmarks to on this target) - the same module the real
    // beauty adapter already reduces tracked landmarks through.
    const face106_em = b.createModule(.{
        .root_source_file = b.path("core/tracking/face106.zig"),
        .target = em_target,
        .optimize = .small,
        .imports = &.{.{ .name = "face", .module = tracking_cores_em.face }},
    });
    abi_em.addImport("face106", face106_em);
    const lens_manifest_em = b.createModule(.{ .root_source_file = b.path("core/lens/manifest.zig"), .target = em_target, .optimize = .small });
    lens_manifest_em.addImport("material", materialModule(b, em_target, .small));
    const lens_trigger_em = b.createModule(.{
        .root_source_file = b.path("core/lens/trigger.zig"),
        .target = em_target,
        .optimize = .small,
        .imports = &.{ .{ .name = "face", .module = tracking_cores_em.face }, .{ .name = "hand", .module = tracking_cores_em.hand }, .{ .name = "pose", .module = tracking_cores_em.pose }, .{ .name = "pet", .module = tracking_cores_em.pet }, .{ .name = "object", .module = tracking_cores_em.object } },
    });
    const lens_animation_em = b.createModule(.{ .root_source_file = b.path("core/lens/animation.zig"), .target = em_target, .optimize = .small });
    const lens_runtime_em = b.createModule(.{
        .root_source_file = b.path("core/lens/runtime.zig"),
        .target = em_target,
        .optimize = .small,
        .imports = &.{
            .{ .name = "graph", .module = graph_em },
            .{ .name = "manifest", .module = lens_manifest_em },
            .{ .name = "trigger", .module = lens_trigger_em },
            .{ .name = "animation", .module = lens_animation_em },
            .{ .name = "face", .module = tracking_cores_em.face },
        },
    });
    abi_em.addImport("manifest", lens_manifest_em);
    abi_em.addImport("trigger", lens_trigger_em);
    lens_runtime_em.addImport("logic", logicModule(b, em_target, .small, lens_trigger_em));
    abi_em.addImport("runtime", lens_runtime_em);
    const image_em = imageStubModule(b, em_target, .small);
    abi_em.addImport("image", image_em);
    render_em.addImport("image", image_em);
    const gltf_stub_em = gltfStubModule(b, em_target, .small, math_em);
    abi_em.addImport("asset", assetStubModule(b, em_target, .small, image_em, gltf_stub_em));
    abi_em.addImport("gltf", gltf_stub_em);

    // A static library, not addObject: with C++ in the module graph,
    // addObject emits an archive that drops the Zig object itself, so the
    // em++ link pulled no goss_* symbol and shipped an engine-less wasm;
    // --whole-archive keeps lazy linking from discarding the exports.
    const gosslens_em_lib = b.addLibrary(.{ .name = "gosslens_web", .root_module = abi_em, .linkage = .static });
    const bgfx_objects = addBgfxWasmObjects(b, em.?, &.{}, webgpu);
    const link = b.addSystemCommand(&.{em.?.em_plus_plus});
    setEmEnv(link, em.?);
    link.addArg("-Wl,--whole-archive");
    link.addFileArg(gosslens_em_lib.getEmittedBin());
    link.addArg("-Wl,--no-whole-archive");
    // The module graph's dependent static libraries do not fold into the
    // emitted archive, so the link takes them alongside, lazily.
    link.addFileArg(buildJoltLib(b, em_target, .small).getEmittedBin());
    link.addFileArg(buildQuickjsLib(b, em_target, .small).getEmittedBin());
    for (bgfx_objects.items) |obj| link.addFileArg(obj);
    if (webgpu) {
        // emdawnwebgpu is this pinned Emscripten's WebGPU port
        // (-sUSE_WEBGPU=1 is gone); ASYNCIFY lets bgfx_init block on
        // Dawn's async adapter/device request. No WebGL2 flags - this
        // artifact only ships after the TS SDK confirms an adapter.
        // Asyncify keeps a separate buffer for the unwound call stack
        // (default 4KB); the engine's activation tree is far deeper than
        // that, so the rewind state gets real room.
        link.addArgs(&.{ "--use-port=emdawnwebgpu", "-sASYNCIFY=1", "-sASYNCIFY_STACK_SIZE=1048576" });
    } else {
        link.addArgs(&.{ "-sUSE_WEBGL2=1", "-sMIN_WEBGL_VERSION=2", "-sMAX_WEBGL_VERSION=2", "-sFULL_ES3=1" });
    }
    link.addArgs(&.{
        "-sALLOW_MEMORY_GROWTH=1",
        // 256MB up front. 64MB (comfortably past what session/
        // engine creation and a frame or two of textures need)
        // was enough until the TS SDK started submitting real
        // RGBA frames through goss_session_submit_frame_rgba_copy
        // - a single still test photo at 2400x3000 is 28.8MB by
        // itself, on top of live 1280x720 camera frames, LUT/
        // makeup textures, and bgfx's own state. Raised as a
        // precaution while chasing a real readback bug that
        // turned out to be unrelated (a stale bgfx view-target
        // binding, fixed at its actual source in abi.zig) -
        // kept anyway since a still-photo-sized upload genuinely
        // is close enough to the old budget to be worth the
        // headroom.
        "-sINITIAL_MEMORY=268435456",
        // The render chain's Zig frames outgrow emscripten's 64KB default
        // stack; a real engine stack keeps frame submission off the guard.
        "-sSTACK_SIZE=4194304",
        // Every goss_* entry point is a real call site the TS SDK
        // reaches dynamically, so EXPORT_ALL keeps them all
        // reachable rather than hand-listing EXPORTED_FUNCTIONS.
        // LINKABLE is also required, or every goss_* export comes
        // back undefined - deprecated upstream but still needed as
        // of this emscripten pin.
        "-sEXPORT_ALL=1",
        "-sLINKABLE=1",
        "-sMODULARIZE=1",
        "-sEXPORT_NAME=GosslensWebModule",
        // GL is the object table a page-made texture is named through for the zero-copy frame road.
        "-sEXPORTED_RUNTIME_METHODS=ccall,cwrap,stringToNewUTF8,UTF8ToString,getValue,setValue,GL",
        // A real ES module (import GosslensWebModule from
        // "./gosslens_web.js") rather than a plain-global
        // factory function a <script> tag would have to expose -
        // the TS SDK's whole build (bun, ESM throughout)
        // already assumes every dependency is import-able.
        "-sEXPORT_ES6=1",
        "-sUSE_ES6_IMPORT_META=1",
    });
    link.addArg("-o");
    const js_out = link.addOutputFileArg("gosslens_web.js");

    const install = b.addInstallDirectory(.{
        .source_dir = js_out.dirname(),
        .install_dir = .{ .custom = if (webgpu) "wasm-emscripten-webgpu" else "wasm-emscripten" },
        .install_subdir = "",
    });
    step.dependOn(&install.step);

    // sdk/ts/demo/ is a real source-tree directory, not under
    // zig-out - addInstallDirectory can't reach it (InstallDir is
    // always rooted at the install prefix), so this step's own build
    // output is the demo's actual input, keeping it from silently
    // testing a stale binary a manual `cp` forgot to re-run.
    const wasm_out = js_out.dirname().path(b, "gosslens_web.wasm");

    // A lazy archive link can silently drop the engine object and still exit
    // zero, shipping a wasm whose first ccall aborts; the export check makes
    // that a build failure instead of a runtime discovery.
    const exports_check_tool = b.addExecutable(.{
        .name = "wasm_exports_check",
        .root_module = b.createModule(.{ .root_source_file = b.path("tools/wasm_exports_check.zig"), .target = b.graph.host, .optimize = .debug }),
    });
    const exports_check = b.addRunArtifact(exports_check_tool);
    exports_check.addFileArg(wasm_out);
    step.dependOn(&exports_check.step);

    const demo_subdir = if (webgpu) "sdk/ts/demo/webgpu/" else "sdk/ts/demo/";
    const demo_copy = b.addUpdateSourceFiles();
    demo_copy.step.dependOn(&exports_check.step);
    demo_copy.addCopyFileToSource(js_out, b.fmt("{s}gosslens_web.js", .{demo_subdir}));
    demo_copy.addCopyFileToSource(wasm_out, b.fmt("{s}gosslens_web.wasm", .{demo_subdir}));
    step.dependOn(&demo_copy.step);
}

// Compiles bgfx, bx, bimg, and astc-encoder for wasm32-emscripten and
// links wasm_bgfx_smoke_driver.cpp against them, through the vendored
// em++ alone - `zig cc`'s own bundled headers shadow libc++'s here and
// break the build.
fn addWasmBgfxSmokeStep(b: *std.Build, step: *std.Build.Step) void {
    const em = emscriptenToolchain(b) orelse {
        step.dependOn(&b.addFail("gosslens: emscripten vendors not synced; run: zig build vendor-sync -- --only emscripten && zig build vendor-sync -- --only emscripten-python").step);
        return;
    };
    const objects = addBgfxWasmObjects(b, em, &.{"adapters/bgfx/wasm_bgfx_smoke_driver.cpp"}, false);

    const link = b.addSystemCommand(&.{em.em_plus_plus});
    setEmEnv(link, em);
    for (objects.items) |obj| link.addFileArg(obj);
    link.addArgs(&.{ "-sUSE_WEBGL2=1", "-sMIN_WEBGL_VERSION=2", "-sMAX_WEBGL_VERSION=2", "-sFULL_ES3=1", "-sALLOW_MEMORY_GROWTH=1" });
    link.addArg("-o");
    const js_out = link.addOutputFileArg("wasm_bgfx_smoke.js");

    const install = b.addInstallDirectory(.{
        .source_dir = js_out.dirname(),
        .install_dir = .{ .custom = "wasm-bgfx-smoke" },
        .install_subdir = "",
    });
    step.dependOn(&install.step);
}

// Compiles bgfx with BGFX_CONFIG_RENDERER_WEBGPU=1 and links
// wasm_webgpu_smoke_driver.cpp against it via em++'s emdawnwebgpu port.
// Upstream bgfx leaves Emscripten out of this define's default-enabled
// platforms, and this project's pinned Emscripten dropped -sUSE_WEBGPU=1
// entirely in favor of this port. Kept fully separate from
// addWasmBgfxSmokeStep's own GLES recipe - two different bgfx renderer
// backends, two different drivers, sharing only addBgfxWasmObjects's
// compile machinery.
fn addWasmWebgpuSmokeStep(b: *std.Build, step: *std.Build.Step) void {
    const em = emscriptenToolchain(b) orelse {
        step.dependOn(&b.addFail("gosslens: emscripten vendors not synced; run: zig build vendor-sync -- --only emscripten && zig build vendor-sync -- --only emscripten-python").step);
        return;
    };
    const objects = addBgfxWasmObjects(b, em, &.{"adapters/bgfx/wasm_webgpu_smoke_driver.cpp"}, true);

    const link = b.addSystemCommand(&.{em.em_plus_plus});
    setEmEnv(link, em);
    for (objects.items) |obj| link.addFileArg(obj);
    link.addArgs(&.{ "-sALLOW_MEMORY_GROWTH=1", "--use-port=emdawnwebgpu", "-sASYNCIFY=1" });
    link.addArg("-o");
    const js_out = link.addOutputFileArg("wasm_webgpu_smoke.js");

    const install = b.addInstallDirectory(.{
        .source_dir = js_out.dirname(),
        .install_dir = .{ .custom = "wasm-webgpu-smoke" },
        .install_subdir = "",
    });
    step.dependOn(&install.step);
}

// The real render.zig - the one binding over bgfx every native SDK
// already runs, not a rewrite - compiled as a wasm32-emscripten object
// and linked against the same real bgfx/bx/bimg/astc-encoder objects
// wasm-bgfx-smoke proves, plus a small Zig driver exporting one probe
// function. Proves the whole mechanism the real web core needs: a Zig
// object and bgfx's C++ objects, from two different compilers, linked
// into one wasm module by em++ alone.
fn addWasmEmscriptenCoreSmokeStep(b: *std.Build, step: *std.Build.Step, shaderc_exe: ?*std.Build.Step.Compile, webgpu: bool) void {
    const em = emscriptenToolchain(b) orelse {
        step.dependOn(&b.addFail("gosslens: emscripten vendors not synced; run: zig build vendor-sync -- --only emscripten && zig build vendor-sync -- --only emscripten-python").step);
        return;
    };
    const shaderc_tool = shaderc_exe orelse {
        step.dependOn(&b.addFail("gosslens: shader compiler unavailable, run zig build vendor-sync").step);
        return;
    };

    const em_target = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .emscripten });
    const math_em = emMathModule(b, em_target);
    const shader_blobs_em = addShaderBlobs(b, shaderc_tool, em_target, .small);
    const makeup_mesh_em = b.createModule(.{ .root_source_file = b.path("core/tracking/makeup_mesh.zig"), .target = em_target, .optimize = .small });
    const face_mesh_topology_em = b.createModule(.{ .root_source_file = b.path("core/tracking/face_mesh_topology.zig"), .target = em_target, .optimize = .small });
    const face_geometry_em = b.createModule(.{ .root_source_file = b.path("core/tracking/face_geometry.zig"), .target = em_target, .optimize = .small });
    const lash_mesh_em = b.createModule(.{ .root_source_file = b.path("core/tracking/lash_mesh.zig"), .target = em_target, .optimize = .small });
    const render_em = b.createModule(.{
        .root_source_file = b.path("adapters/bgfx/render.zig"),
        .target = em_target,
        .optimize = .small,
        .imports = &.{
            .{ .name = "math", .module = math_em },
            .{ .name = "shader_blobs", .module = shader_blobs_em },
            .{ .name = "makeup_mesh", .module = makeup_mesh_em },
            .{ .name = "face_mesh_topology", .module = face_mesh_topology_em },
            .{ .name = "face_geometry", .module = face_geometry_em },
            .{ .name = "lash_mesh", .module = lash_mesh_em },
        },
    });
    render_em.addIncludePath(b.path(".vendor/bgfx/include"));
    render_em.addIncludePath(b.path(".vendor/bx/include"));
    // Real linking against emscripten's libc only happens later, at the
    // em++ link step - this is an object-only build, so bgfx.h's own
    // #include <stdlib.h> just needs the emscripten sysroot's headers
    // on the search path, not Zig's own (nonexistent, for this target)
    // libc linkage.
    render_em.addSystemIncludePath(b.path(".vendor/emscripten/emscripten/cache/sysroot/include"));
    render_em.addImport("image", imageStubModule(b, em_target, .small));
    addBgfxCallbacks(b, render_em);
    attachC(b, render_em, "c", "adapters/bgfx/render_c.h");

    const driver_em = b.createModule(.{
        .root_source_file = b.path("adapters/bgfx/wasm_emscripten_core_smoke.zig"),
        .target = em_target,
        .optimize = .small,
        .imports = &.{.{ .name = "render", .module = render_em }},
    });
    driver_em.link_libc = true;
    const zig_obj = b.addObject(.{ .name = "wasm_emscripten_core_smoke", .root_module = driver_em });

    const objects = addBgfxWasmObjects(b, em, &.{}, webgpu);
    const link = b.addSystemCommand(&.{em.em_plus_plus});
    setEmEnv(link, em);
    link.addFileArg(zig_obj.getEmittedBin());
    for (objects.items) |obj| link.addFileArg(obj);
    if (webgpu) {
        link.addArgs(&.{ "--use-port=emdawnwebgpu", "-sASYNCIFY=1" });
    } else {
        link.addArgs(&.{ "-sUSE_WEBGL2=1", "-sMIN_WEBGL_VERSION=2", "-sMAX_WEBGL_VERSION=2", "-sFULL_ES3=1" });
    }
    link.addArgs(&.{
        "-sALLOW_MEMORY_GROWTH=1",
        "-sEXPORTED_FUNCTIONS=_ck_core_smoke_probe,_ck_core_smoke_render_frame,_ck_core_smoke_read_texture,_malloc,_free",
        "-sEXPORTED_RUNTIME_METHODS=ccall,cwrap,UTF8ToString",
        "-sMODULARIZE=1",
        "-sEXPORT_NAME=CoreSmokeModule",
    });
    link.addArg("-o");
    const js_out = link.addOutputFileArg("wasm_emscripten_core_smoke.js");

    const install = b.addInstallDirectory(.{
        .source_dir = js_out.dirname(),
        .install_dir = .{ .custom = if (webgpu) "wasm-emscripten-core-smoke-webgpu" else "wasm-emscripten-core-smoke" },
        .install_subdir = "",
    });
    step.dependOn(&install.step);
}

// Compiles the kit's shaders with the vendored compiler at build time and
// exposes the blobs as one embedded module, per backend profile.
fn addShaderBlobs(b: *std.Build, shaderc_exe: *std.Build.Step.Compile, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Module {
    const wf = b.addWriteFiles();
    var source: std.ArrayList(u8) = .empty;

    // The reference import: an upstream-contract shader taken through the same
    // importer a package's own import uses, then compiled for every backend
    // like any other shader here.
    const import_exe = b.addExecutable(.{
        .name = "gosslens-transition-import",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/transition_import.zig"),
            .target = b.graph.host,
            .optimize = .Debug,
            .imports = &.{.{ .name = "edit", .module = editModule(b, b.graph.host, .Debug, fftModule(b, b.graph.host, .Debug)) }},
        }),
    });
    const import_run = b.addRunArtifact(import_exe);
    import_run.setCwd(b.path("."));
    import_run.addFileArg(b.path("lenses/transitions/fade.glsl"));
    const imported_pass = import_run.addOutputFileArg("fs_transition_fade.sc");

    // The qualified look shaders, each taken through the same importer, plus
    // one from the library whose author's own helper function must compile.
    const look_imports = [_]struct { stem: []const u8, path: []const u8 }{
        .{ .stem = "paper_tear", .path = "lenses/transitions/paper_tear.glsl" },
        .{ .stem = "film_burn", .path = "lenses/transitions/film_burn.glsl" },
        .{ .stem = "digital_glitch", .path = "lenses/transitions/digital_glitch.glsl" },
        .{ .stem = "luma_wipe", .path = "lenses/transitions/luma_wipe.glsl" },
        .{ .stem = "swirl", .path = "spec/transition/1.0/library/swirl.glsl" },
    };
    var look_passes: [look_imports.len]std.Build.LazyPath = undefined;
    for (look_imports, 0..) |look, at| {
        const run = b.addRunArtifact(import_exe);
        run.setCwd(b.path("."));
        run.addFileArg(b.path(look.path));
        look_passes[at] = run.addOutputFileArg(b.fmt("fs_transition_{s}.sc", .{look.stem}));
    }

    const Shader = struct {
        name: []const u8,
        kind: []const u8,
        source_dir: []const u8 = "adapters/bgfx/shaders",
        varyingdef: []const u8 = "adapters/bgfx/shaders/varying.def.sc",
        generated: ?std.Build.LazyPath = null,
    };
    const fixed_shaders = [_]Shader{
        .{ .name = "fs_transition_fade", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc", .generated = imported_pass },

        .{ .name = "vs_preview", .kind = "vertex" },
        .{ .name = "fs_preview_rgba", .kind = "fragment" },
        .{ .name = "fs_preview_nv12", .kind = "fragment" },
        // The one fixed vertex contract every lens shader pass compiles
        // against - source and varying def both live under
        // lenses/shaders/, not the engine's own preview shader
        // directory, since that's the contract lens authors read.
        .{ .name = "vs_lens_pass", .kind = "vertex", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "vs_lens_pass_instanced", .kind = "vertex", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_instanced.def.sc" },
        .{ .name = "vs_model_lit", .kind = "vertex", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_model_lit.def.sc" },
        .{ .name = "vs_shadow", .kind = "vertex", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_model_lit.def.sc" },
        // lut.pass's own fixed fragment shader - kit-authored like the
        // vertex contract above, not per-lens, so it compiles here once
        // rather than through the validator's per-lens shader stage.
        .{ .name = "fs_lut_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // blend.pass's own fixed fragment shader, same reasoning as
        // fs_lut_pass above.
        .{ .name = "fs_blend_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // One frame of a join between two shots, by the transition registry's
        // recipe. The same arithmetic as the CPU reference, so a preview and
        // an export are the same edit.
        .{ .name = "fs_join_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // beauty.face's smooth effect blends toward this separable
        // blur, run twice (horizontal then vertical) by the two
        // different u_blurStep values the caller submits it with, same
        // program both times.
        .{ .name = "fs_blur_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_dof_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_fog_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_outline_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_tint_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // occluder.pass's own fixed head-occluder shader, same kit-authored
        // reasoning as fs_smooth_pass below.
        .{ .name = "fs_occluder_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // cutout.pass's own fixed face-isolation shader: the face matte keys the
        // frame through, the rest goes flat color, same reasoning as fs_smooth.
        .{ .name = "fs_cutout_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_cutout_sticker", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_inpaint_coherence", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_smooth_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // retouch.pass's own fixed fragment shader: a mode-branched selective
        // skin filter (edge-aware blemish smooth or T-zone shine matte), same
        // kit-authored reasoning as fs_smooth_pass above.
        .{ .name = "fs_retouch_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // matte.refine's own fixed guided-filter fragment shader, same
        // kit-authored reasoning as fs_smooth_pass above.
        .{ .name = "fs_matte_refine", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_stylize_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // edge.pass's three fixed fragment shaders: a grayscale-and-sobel
        // stage (single-pass magnitude or canny's directional variant), then
        // canny's non-maximum suppression and weak-pixel hysteresis, run
        // either side of the shared separable blur.
        .{ .name = "fs_edge_sobel", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_edge_nms", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_edge_hyst", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // warp.pass's own fixed fragment shader: one geometric distortion
        // that branches on its mode uniform (glass sphere, sphere refraction,
        // bulge, pinch, swirl), resampling the frame at a displaced UV.
        .{ .name = "fs_warp_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_trail_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_ssr_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_env_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_envmap_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // grade.pass's own fixed fragment shader: a parametric color
        // grade (exposure, contrast, saturation, temperature), same
        // reasoning as fs_lut_pass above.
        .{ .name = "fs_grade_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_dehaze_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_relight_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_glare_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_vignette_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_fxaa_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_taa_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_upscale_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_grain_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_flare_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_volume_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_lowlight_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_undistort_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_awb_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_stabilize_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_zoom_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_dereflect_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_harmonize_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_inpaint_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_rolling_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_parallax_pass", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // layout.composite's per-source blend: opacity, a matte from the
        // source's own alpha, or a chroma-key, drawn over the frame below.
        .{ .name = "fs_composite_source", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // bloom.pass's two fixed fragment shaders: a bright-pass extract
        // and an additive composite, run either side of the shared
        // separable blur, same reasoning as fs_lut_pass above.
        .{ .name = "fs_bloom_extract", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_bloom_composite", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // beauty.face's own fixed fragment shader: smooth and whiten,
        // same reasoning as fs_lut_pass above.
        .{ .name = "fs_beauty_face", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // beauty.reshape's own fixed fragment shader: thin_face and
        // big_eye, same reasoning as fs_lut_pass above.
        .{ .name = "fs_beauty_reshape", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // reshape.bank's own fixed fragment shader: the sixty-six per-region
        // face sculpt, same reasoning as fs_lut_pass above.
        .{ .name = "fs_reshape_bank", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_reshape_body", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        // beauty.lipstick/beauty.blusher's own mesh vertex stage - its
        // own varying def, a_position is vec2 here, not the vec3 every
        // other vertex contract in this project shares.
        .{ .name = "vs_makeup", .kind = "vertex", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_makeup.def.sc" },
        // beauty.lipstick/beauty.blusher's own fixed fragment shader,
        // same reasoning as fs_lut_pass above.
        .{ .name = "fs_makeup", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_makeup.def.sc" },
        // paint.face's own fixed fragment shader: the lens texture laid onto
        // the tracked face through the makeup mesh UVs, masked to a channel
        // and blended over the skin. Shares vs_makeup's vec2 vertex contract.
        .{ .name = "fs_paint_face", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_makeup.def.sc" },
        // face.swap's own vertex and fragment stages: the mesh vertex stage
        // carries a third stream, the per-vertex seam feather, beside the
        // position and canonical UV, and the fragment stage warps the donor
        // face onto the tracked mesh and feathers it into the surrounding skin.
        .{ .name = "vs_face_swap", .kind = "vertex", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_face_swap.def.sc" },
        .{ .name = "fs_face_swap", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_face_swap.def.sc" },
        // mesh.lashes' own fixed fragment shader: the lash strip combed into
        // strands and blended over the frame in its tint. Shares vs_makeup's
        // vec2 vertex contract, the strip's live positions in screen UV.
        .{ .name = "fs_lashes", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_makeup.def.sc" },
        // model.gltf's own fixed fragment shader: a flat material-tint
        // fill, same reasoning as fs_lut_pass above - pairs with the
        // shared vs_lens_pass.sc vertex contract, not its own stage.
        .{ .name = "fs_model", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying.def.sc" },
        .{ .name = "fs_model_lit", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_model_lit.def.sc" },
        .{ .name = "fs_shadow", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_model_lit.def.sc" },
        // A camera-facing particle sprite: its own vertex stage expands each
        // centre into a quad corner, so it carries its own varying def (a
        // corner and life, not the shared texcoord).
        .{ .name = "vs_billboard", .kind = "vertex", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_billboard.def.sc" },
        .{ .name = "fs_billboard", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_billboard.def.sc" },
        // gaussian splat render: the same faded-billboard vertex contract, with
        // the corner pre-oriented into the projected covariance ellipse and the
        // fragment evaluating the anisotropic gaussian for a sorted over-blend.
        .{ .name = "vs_splat", .kind = "vertex", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_billboard.def.sc" },
        .{ .name = "fs_splat", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_billboard.def.sc" },
        // draw.board's ribbon: a flat per-vertex color pass, its own varying
        // def since a_position is vec2 in screen space and it carries a
        // vertex color rather than the shared texcoord.
        .{ .name = "vs_brush", .kind = "vertex", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_brush.def.sc" },
        .{ .name = "fs_brush", .kind = "fragment", .source_dir = "lenses/shaders", .varyingdef = "lenses/shaders/varying_brush.def.sc" },
    };
    const profiles = [_]struct { profile: []const u8, platform: []const u8, tag: []const u8 }{
        .{ .profile = "metal", .platform = "ios", .tag = "metal" },
        .{ .profile = "spirv", .platform = "android", .tag = "spirv" },
        .{ .profile = "300_es", .platform = "android", .tag = "essl" },
        // Same GLSL ES 3.00 profile Android's essl blobs target - bgfx
        // reports OPENGLES for both - but compiled for asm.js rather
        // than android, its own tag since shaderc's platform argument
        // can affect the preprocessor defines it injects.
        .{ .profile = "300_es", .platform = "asm.js", .tag = "essl_web" },
        // shaderc.cpp reads WGSL output via SPIR-V through
        // tint::SpirvToWgsl, so this routes through the same SPIR-V
        // front end every other profile here does, just a different
        // back end.
        .{ .profile = "wgsl", .platform = "asm.js", .tag = "wgsl" },
    };
    const compute_backends = [_]struct { profile: []const u8, platform: []const u8, tag: []const u8 }{
        .{ .profile = "spirv", .platform = "android", .tag = "spirv" },
        .{ .profile = "metal", .platform = "ios", .tag = "metal" },
    };
    // cs_nv12_to_rgba drives the native Vulkan path (spirv only); cs_particle
    // runs the particle sim on the GPU on both backends.
    const computes = [_]struct { name: []const u8, backends: []const []const u8 }{
        .{ .name = "cs_nv12_to_rgba", .backends = &.{"spirv"} },
        .{ .name = "cs_particle", .backends = &.{ "spirv", "metal" } },
    };
    for (computes) |compute| {
        for (compute_backends) |be| {
            var wanted = false;
            for (compute.backends) |w| {
                if (std.mem.eql(u8, w, be.tag)) wanted = true;
            }
            if (!wanted) continue;
            const run = b.addRunArtifact(shaderc_exe);
            run.addArg("-f");
            run.addFileArg(b.path(b.fmt("adapters/bgfx/shaders/{s}.sc", .{compute.name})));
            run.addArg("-o");
            const out_name = b.fmt("{s}.{s}.bin", .{ compute.name, be.tag });
            const out = run.addOutputFileArg(out_name);
            run.addArgs(&.{ "--type", "compute", "--platform", be.platform, "-p", be.profile });
            run.addArg("-i");
            run.addDirectoryArg(b.path(".vendor/bgfx/src"));
            _ = wf.addCopyFile(out, out_name);
            source.appendSlice(b.allocator, b.fmt("pub const {s}_{s} = @embedFile(\"{s}\");\n", .{ compute.name, be.tag, out_name })) catch @panic("oom");
        }
    }
    var shaders: std.ArrayList(Shader) = .empty;
    shaders.appendSlice(b.allocator, &fixed_shaders) catch @panic("oom");
    for (look_imports, look_passes) |look, pass| {
        shaders.append(b.allocator, .{
            .name = b.fmt("fs_transition_{s}", .{look.stem}),
            .kind = "fragment",
            .source_dir = "lenses/shaders",
            .varyingdef = "lenses/shaders/varying.def.sc",
            .generated = pass,
        }) catch @panic("oom");
    }

    for (shaders.items) |shader| {
        for (profiles) |profile| {
            const run = b.addRunArtifact(shaderc_exe);
            run.addArg("-f");
            if (shader.generated) |path| {
                run.addFileArg(path);
            } else {
                run.addFileArg(b.path(b.fmt("{s}/{s}.sc", .{ shader.source_dir, shader.name })));
            }
            run.addArg("-o");
            const out_name = b.fmt("{s}.{s}.bin", .{ shader.name, profile.tag });
            const out = run.addOutputFileArg(out_name);
            run.addArgs(&.{ "--type", shader.kind, "--platform", profile.platform, "-p", profile.profile, "--varyingdef" });
            run.addFileArg(b.path(shader.varyingdef));
            run.addArg("-i");
            run.addDirectoryArg(b.path(".vendor/bgfx/src"));
            _ = wf.addCopyFile(out, out_name);
            source.appendSlice(b.allocator, b.fmt("pub const {s}_{s} = @embedFile(\"{s}\");\n", .{ shader.name, profile.tag, out_name })) catch @panic("oom");
        }
    }
    const root = wf.add("shader_blobs.zig", source.items);
    return b.createModule(.{ .root_source_file = root, .target = target, .optimize = optimize });
}

// The engine-owned bgfx diagnostics callbacks and heap counter ride with
// every module that compiles render.zig; plain C so va_list handling stays
// portable, c11 for the atomics the counter needs.
fn addBgfxCallbacks(b: *std.Build, module: *std.Build.Module) void {
    module.addCSourceFile(.{
        .file = b.path("adapters/bgfx/callbacks.c"),
        .flags = &.{ "-std=c11", "-fno-sanitize=undefined" },
    });
}

fn addCxxDir(b: *std.Build, module: *std.Build.Module, dir: []const u8, flags: []const []const u8, exclude: []const []const u8) void {
    const files = listFiles(b, dir, ".cpp") orelse return;
    outer: for (files) |file| {
        for (exclude) |bad| {
            if (std.mem.endsWith(u8, file, bad)) continue :outer;
        }
        module.addCSourceFile(.{ .file = b.path(file), .flags = flags });
    }
}

// .zigversion is the single place the version is written and a mismatching
// version fails closed here. It is a VERSION check: a different build of the
// same version, a distribution's own rebuild say, answers the same string and
// passes, so the note below says which compiler actually ran.
fn enforcePinnedZig(b: *std.Build) void {
    const raw = readFromRoot(b, ".zigversion", .limited(128)) catch |err|
        std.process.fatal("gosslens: cannot read .zigversion: {t}", .{err});
    const pinned = std.mem.trim(u8, raw, " \t\r\n");
    if (std.mem.eql(u8, pinned, builtin.zig_version_string)) {
        // Two builds of one version are not the same compiler, and the
        // difference has shown up in build-runner behaviour, so a build that did
        // not come from tools/toolchain-sync or a nix shell says so once.
        const local = fromRoot(b, ".local/zig");
        const exe = b.graph.zig_exe;
        if (std.mem.indexOf(u8, exe, local) == null and std.mem.indexOf(u8, exe, "/nix/store/") == null) {
            std.debug.print("gosslens: building with {s}, not the toolchain tools/toolchain-sync installs\n", .{exe});
        }
        return;
    }
    if (b.graph.environ_map.get("GOSS_ALLOW_ZIG_MISMATCH") != null) {
        std.debug.print("gosslens: shadow lane: building with Zig {s} against pin {s}\n", .{ builtin.zig_version_string, pinned });
        return;
    }
    std.process.fatal("gosslens: expected Zig {s}, found {s}, run tools/toolchain-sync", .{ pinned, builtin.zig_version_string });
}

/// The arguments after "--" on the zig build line. The configure phase cannot see them, so
/// the step asks for them itself when it runs.
fn addUserArgs(run: *std.Build.Step.Run) void {
    run.addPassthruArgs();
}

/// The same, with a default when nothing followed "--". The default is always given and the
/// passthrough follows it, so an override lands after the default and wins.
fn addUserArgsOr(run: *std.Build.Step.Run, default: []const []const u8) void {
    run.addArgs(default);
    run.addPassthruArgs();
}

/// The directory holding build.zig.
fn rootDir(b: *std.Build) std.Build.Cache.Directory {
    return buildRoot(b).root_dir;
}

/// A path under the directory holding build.zig, as a string, for the C compiler flags and
/// the external tools that take one.
fn fromRoot(b: *std.Build, sub_path: []const u8) []const u8 {
    return b.pathJoin(&.{ rootDir(b).path orelse ".", sub_path });
}

/// Whether every one of these vendored files is in the tree. The answer picks which modules
/// exist, so it is declared: a file that is there by its own metadata, and one that is not by
/// the nearest directory above it that is, whose entries change the moment it arrives, which
/// is what a vendor-sync between two builds needs.
fn vendorHas(b: *std.Build, sub_paths: []const []const u8) bool {
    var all = true;
    for (sub_paths) |sub_path| {
        if (rootDir(b).handle.access(b.graph.io, sub_path, .{})) {
            b.dependOnFileMetadata(b.path(sub_path));
        } else |_| {
            all = false;
            b.dependOnDirectoryContents(b.path(nearestDir(b, sub_path)));
        }
    }
    return all;
}

/// The deepest directory at or above this path that is there, the build root at worst.
fn nearestDir(b: *std.Build, sub_path: []const u8) []const u8 {
    var at = sub_path;
    while (std.fs.path.dirname(at)) |parent| : (at = parent) {
        if (rootDir(b).handle.access(b.graph.io, parent, .{})) return parent else |_| {}
    }
    return ".";
}

/// A file under the build root, read while the graph is being built. What it holds steers the
/// graph, so a change to it makes the configuration again.
fn readFromRoot(b: *std.Build, sub_path: []const u8, limit: std.Io.Limit) ![]u8 {
    const bytes = try rootDir(b).handle.readFileAlloc(b.graph.io, sub_path, b.allocator, limit);
    b.dependOnFileContents(b.path(sub_path));
    return bytes;
}

/// A directory under the build root, opened while the graph is being built to list what it
/// holds. The listing steers the graph, so a file added to or removed from it makes the
/// configuration again. Only its own entries are read, so a deep tree costs one hash a level.
fn openDirFromRoot(b: *std.Build, dir_path: []const u8) ?std.Io.Dir {
    const dir = rootDir(b).handle.openDir(b.graph.io, dir_path, .{ .iterate = true }) catch {
        b.dependOnDirectoryContents(b.path(nearestDir(b, dir_path)));
        return null;
    };
    b.dependOnDirectoryContents(b.path(dir_path));
    return dir;
}

/// A program on PATH. Searching it observes the host, so the configuration this build
/// produces is not cached; the callers are optional tools whose steps stay off without them.
fn findProgram(b: *std.Build, names: []const []const u8) ![]const u8 {
    return b.findProgram(.{ .names = names }) orelse error.FileNotFound;
}
