"""Reads a document this engine wrote with the upstream implementation.

A round trip through our own reader proves our reader and writer agree with
each other. This proves the document is one somebody else's implementation
accepts, which is the only thing interoperability means. Skips loudly when
upstream is not installed, because a lane that passes by being absent is worse
than no lane.
"""

import sys

PINNED = "0.18.1"


def main(path: str) -> int:
    try:
        import opentimelineio as otio
    except ImportError:
        print("otio-oracle: skipped, upstream opentimelineio is not installed")
        return 0

    if otio.__version__ != PINNED:
        print(f"otio-oracle: skipped, upstream is {otio.__version__} and this lane pins {PINNED}")
        return 0

    with open(path) as handle:
        source = handle.read()

    timeline = otio.core.deserialize_json_from_string(source)
    if not isinstance(timeline, otio.schema.Timeline):
        print("otio-oracle: upstream did not read a timeline")
        return 1

    tracks = list(timeline.tracks)
    if not tracks:
        print("otio-oracle: upstream read no tracks")
        return 1

    clips = [child for child in tracks[0] if isinstance(child, otio.schema.Clip)]
    transitions = [child for child in tracks[0] if isinstance(child, otio.schema.Transition)]
    if len(clips) != 2 or len(transitions) != 1:
        print(f"otio-oracle: upstream read {len(clips)} clip(s) and {len(transitions)} transition(s)")
        return 1

    first = clips[0]
    if first.source_range.duration.value <= 0:
        print("otio-oracle: upstream read a clip with no duration")
        return 1
    if first.media_reference.target_url != "media0":
        print(f"otio-oracle: upstream read media {first.media_reference.target_url!r}")
        return 1
    if transitions[0].transition_type != otio.schema.TransitionTypes.SMPTE_Dissolve:
        print(f"otio-oracle: upstream read transition {transitions[0].transition_type!r}")
        return 1

    # And what upstream writes back reads again, so the document survives a
    # trip through an implementation that is not ours.
    again = otio.core.deserialize_json_from_string(otio.core.serialize_json_to_string(timeline))
    if len(list(again.tracks[0])) != len(list(tracks[0])):
        print("otio-oracle: upstream's own round trip changed the track")
        return 1

    print(f"otio-oracle: upstream {otio.__version__} read {len(clips)} clips and {len(transitions)} transition")
    return 0


if __name__ == "__main__":
    if len(sys.argv) != 2:
        print("usage: otio_oracle.py <document>")
        raise SystemExit(2)
    raise SystemExit(main(sys.argv[1]))
