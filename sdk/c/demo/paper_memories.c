/*
 * The benchmark slice a developer actually runs: check the signed package,
 * build the reel from stills, read it back as a project and pace an export.
 * The published surface and nothing else.
 */

#include <gosslens.h>

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define CHECK(expr)                                                        \
    do {                                                                   \
        goss_status _s = (expr);                                           \
        if (_s != GOSS_OK) {                                               \
            fprintf(stderr, "%s -> status %d\n", #expr, (int)_s);          \
            return 1;                                                      \
        }                                                                  \
    } while (0)

/* A hex line as the bytes it spells, which is how the authoring tool writes a
 * key and a signature beside a package. */
static size_t unhex(const char *text, uint8_t *out, size_t capacity) {
    size_t written = 0;
    for (size_t at = 0; text[at] && text[at + 1] && written < capacity; at += 2) {
        if (text[at] == '\n' || text[at] == '\r') break;
        unsigned value = 0;
        if (sscanf(&text[at], "%2x", &value) != 1) break;
        out[written++] = (uint8_t)value;
    }
    return written;
}

static size_t slurp(const char *path, uint8_t *out, size_t capacity) {
    FILE *file = fopen(path, "rb");
    if (!file) return 0;
    size_t read = fread(out, 1, capacity, file);
    fclose(file);
    return read;
}

int main(void) {
    CHECK(goss_abi_check(GOSS_ABI_CALLER));

    /* The package first: a host checks what it was handed before anything
     * inside it runs. */
    static uint8_t archive[1 << 22];
    const size_t archive_len = slurp("zig-out/packages/paper-memories.glens", archive, sizeof archive);
    if (archive_len > 0) {
        static uint8_t key_text[256];
        static uint8_t signature_text[256];
        uint8_t key[32];
        uint8_t signature[64];
        slurp("zig-out/packages/paper-memories.key.pub", key_text, sizeof key_text - 1);
        slurp("zig-out/packages/paper-memories.glens.sig", signature_text, sizeof signature_text - 1);
        const size_t key_len = unhex((const char *)key_text, key, sizeof key);
        const size_t signature_len = unhex((const char *)signature_text, signature, sizeof signature);
        uint32_t verified = 0;
        CHECK(goss_lens_verify_package(archive, archive_len, key, key_len, signature, signature_len, &verified));
        printf("package %zu bytes, signature %s\n", archive_len, verified ? "verifies" : "does not verify");
        if (!verified) return 1;
    } else {
        printf("package absent, run zig build paper-package\n");
    }

    goss_engine_config config = {0};
    goss_engine *engine = NULL;
    CHECK(goss_engine_create(&config, &engine));

    uint32_t autocut = 0;
    CHECK(goss_engine_autocut_open(engine, &autocut));

    /* Four stills, each its own colour, which is what a person hands this
     * template: their own pictures. */
    enum { side = 64 };
    static uint8_t still[side * side * 4];
    for (uint32_t index = 0; index < 4; index += 1) {
        for (size_t pixel = 0; pixel < side * side; pixel += 1) {
            still[pixel * 4 + 0] = (uint8_t)(40 + index * 50);
            still[pixel * 4 + 1] = (uint8_t)(90 + (pixel % 64));
            still[pixel * 4 + 2] = (uint8_t)(200 - index * 40);
            still[pixel * 4 + 3] = 255;
        }
        uint32_t item = 0;
        CHECK(goss_engine_autocut_add_photo(engine, autocut, still, side, side, &item));
    }

    goss_autocut_plan plan = {0};
    CHECK(goss_engine_autocut_plan(engine, autocut, NULL, 0, 0xFFFFFFFFu, 11, &plan));
    printf("reel %u cut(s) over %lld us\n", plan.cut_count, (long long)plan.duration_us);

    /* The reel as an editable project, which is the canonical object, and the
     * export cadence it covers. */
    uint32_t project = 0;
    CHECK(goss_project_from_autocut(engine, autocut, (const uint8_t *)"item", 4, &project));
    uint32_t tracks = 0;
    CHECK(goss_project_track_count(engine, project, &tracks));

    goss_export_walk walk = {0};
    CHECK(goss_project_export_walk(engine, project, 30000, 1001, 48000, &walk));
    printf("project %u track(s), export %lld frame(s) and %lld sample(s)\n",
           tracks, (long long)walk.frames, (long long)walk.samples);

    /* What this build can do, asked rather than assumed. */
    goss_project_capabilities capabilities = {0};
    CHECK(goss_project_read_capabilities(engine, &capabilities));
    printf("project api: %u track role(s), %u transition(s), interchange %u.%u.%u\n",
           capabilities.track_roles, capabilities.transitions,
           capabilities.interchange_major, capabilities.interchange_minor, capabilities.interchange_patch);

    /* And the captions a player reads, with no knowledge of this engine. */
    size_t vtt_len = 0;
    goss_status vtt = goss_engine_autocut_to_vtt(engine, autocut, NULL, 0, &vtt_len);
    printf("captions: %s\n", vtt == GOSS_OK ? "written" : "none on this reel");

    goss_project_close(engine, project);
    goss_engine_autocut_close(engine, autocut);
    goss_engine_destroy(engine);
    printf("paper memories slice: ok\n");
    return 0;
}
